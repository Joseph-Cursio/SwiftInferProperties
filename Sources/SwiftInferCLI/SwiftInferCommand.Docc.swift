import ArgumentParser
import Foundation
import SwiftInferCore

/// What a `docc` run would write and say.
struct DoccPlan {
    let properties: [DoccProperty]
    let pages: [DoccPage]
    let outputDir: URL
    /// The passes left out, for the author. `nil` when there are none.
    let withheld: String?
    let warnings: [String]
}

/// V1.142 — `swift-infer docc` subcommand. Emits DocC documentation for the
/// **verified** properties in `.swiftinfer/index.json` — those with a
/// `measured-bothPass` record in `.swiftinfer/verify-evidence.json` that tried
/// every action, on the code as it is now. See `DoccPageBuilder` for the gate rationale.
///
/// Non-invasive by default: writes to `.swiftinfer/docc/` (tool-owned), not
/// the user's source tree. Point `--output` at a real `<Target>.docc/
/// Extensions/` directory to integrate the pages into a DocC catalog.
public extension SwiftInferCommand {

    struct Docc: AsyncParsableCommand {

        public static let configuration = CommandConfiguration(
            commandName: "docc",
            abstract: "Generate DocC docs for VERIFIED properties only "
                + "(measured `bothPass` in verify-evidence). Inferred-but-unverified "
                + "properties are never documented, nor are passes that left "
                + "some actions untried or whose code has changed since."
        )

        @Option(
            name: .long,
            help: """
            Override the package root for the index / evidence walk-up, and for the \
            source each pass is checked against.
            """
        )
        public var directory: String?

        @Option(
            name: .long,
            help: "Path to a specific index file (default: <package-root>/.swiftinfer/index.json)."
        )
        public var indexPath: String?

        @Option(
            name: .long,
            help: """
            Path to a specific verify-evidence file (default: \
            <package-root>/.swiftinfer/verify-evidence.json).
            """
        )
        public var evidencePath: String?

        @Option(
            name: .long,
            help: """
            Output directory for the generated `.md` pages (default: \
            <package-root>/.swiftinfer/docc). Point at a `<Target>.docc/Extensions` \
            dir to feed a DocC catalog directly.
            """
        )
        public var output: String?

        @Flag(
            name: .long,
            help: "List what would be written without creating files."
        )
        public var dryRun: Bool = false

        public init() { /* no-op */ }

        public func run() throws {
            guard let plan = try prepare() else {
                print("No .swiftinfer/index.json found. Run `swift-infer index --target <X>` first.")
                return
            }
            for warning in plan.warnings {
                FileHandle.standardError.write(Data("warning: \(warning)\n".utf8))
            }
            if let withheld = plan.withheld { print(withheld) }

            guard !plan.pages.isEmpty else {
                guard plan.withheld == nil else {
                    print("Nothing else is verified, so no pages were written.")
                    return
                }
                print(
                    "No verified properties to document. "
                        + "Run `swift-infer verify --all-from-index` to produce measured evidence, then re-run."
                )
                return
            }
            if !dryRun { try DoccPageBuilder.write(plan.pages, to: plan.outputDir) }
            print(Self.summary(
                properties: plan.properties, pages: plan.pages, outputDir: plan.outputDir, dryRun: dryRun
            ))
        }

        /// `nil` when there is no index.
        func prepare() throws -> DoccPlan? {
            let directoryURL = URL(fileURLWithPath: directory ?? ".")
            let explicitIndex = indexPath.map { URL(fileURLWithPath: $0) }
            guard let resolvedIndex = explicitIndex ?? Self.resolveIndexPath(startingFrom: directoryURL) else {
                return nil
            }
            let now = SwiftInferCommand.Index.isoTimestamp(from: Date())
            let indexLoad = IndexStore.load(from: resolvedIndex, nowTimestamp: now)
            let sourceRoot = Self.sourceRoot(index: resolvedIndex, directory: directory)
            let evidenceLoad = VerifyEvidenceStore.load(
                startingFrom: sourceRoot,
                explicitPath: evidencePath.map { URL(fileURLWithPath: $0) }
            )
            let gate = try Self.gate(evidenceLoad.log, index: indexLoad.index, packageRoot: sourceRoot)
            let properties = DoccPageBuilder.verifiedProperties(in: indexLoad.index, verified: gate.verified)
            let pages = DoccPageBuilder.pages(from: properties)

            // Default output is tool-owned (never mutate the source tree).
            let outputDir = output.map { URL(fileURLWithPath: $0) }
                ?? resolvedIndex
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent(".swiftinfer/docc")
            let stale = DoccPageBuilder.stalePages(
                index: indexLoad.index, log: evidenceLoad.log, pages: pages, outputDir: outputDir
            )
            return DoccPlan(
                properties: properties,
                pages: pages,
                outputDir: outputDir,
                withheld: Self.withheldNote(gate, index: indexLoad.index),
                warnings: indexLoad.warnings + evidenceLoad.warnings + stale.map {
                    "\($0.path) is from an earlier run, and docc doesn't write it now: each law on it is "
                        + "no longer verified, or is on another page. Delete it, unless another package wrote it."
                }
            )
        }

        /// The package whose evidence is read, and whose source it is checked against. Without a
        /// `--directory`, that is the one the index sits in; an index kept outside any package
        /// leaves only the current directory to go by.
        private static func sourceRoot(index: URL, directory: String?) -> URL {
            let folder = index.deletingLastPathComponent()
            let findRoot = SwiftInferCommand.Verify.findPackageRoot
            if directory == nil, let root = findRoot(folder) { return root }
            return findRoot(URL(fileURLWithPath: directory ?? ".")) ?? folder.deletingLastPathComponent()
        }

        /// Check every pass against the source as it is now.
        private static func gate(
            _ log: VerifyEvidenceLog,
            index: IndexStore.Index,
            packageRoot: URL
        ) throws -> DoccPageBuilder.Gate {
            let passed = log.records.filter { $0.outcome == .measuredBothPass }
            return DoccPageBuilder.gate(
                log,
                index: index,
                currentFingerprints: try CurrentFingerprints.of(
                    index,
                    checking: Set(passed.map(\.identityHash)),
                    packageRoot: packageRoot,
                    diagnostics: StderrDiagnosticOutput()
                )
            )
        }

        /// `nil` when nothing was left out.
        private static func withheldNote(_ gate: DoccPageBuilder.Gate, index: IndexStore.Index) -> String? {
            let partial = DoccPageBuilder.withheld(in: index, notes: gate.partial)
            let stale = DoccPageBuilder.withheld(in: index, notes: gate.stale)
            guard !partial.isEmpty || !stale.isEmpty else { return nil }
            return withheldNote(partial: partial.map(\.line), stale: stale.map(\.line))
        }

        static func withheldNote(partial: [String], stale: [String]) -> String {
            func section(_ lines: [String], _ singular: String, _ plural: String, _ why: String) -> [String] {
                guard !lines.isEmpty else { return [] }
                return ["Left out \(lines.count) \(lines.count == 1 ? singular : plural) \(why):"]
                    + lines.map { "  \($0)" }
            }
            return (section(partial, "invariant", "invariants", "that passed without fully trying every action")
                + section(stale, "property", "properties", "whose pass can't be matched to the current code"))
                .joined(separator: "\n")
        }

        static func summary(
            properties: [DoccProperty],
            pages: [DoccPage],
            outputDir: URL,
            dryRun: Bool
        ) -> String {
            let verb = dryRun ? "Would write" : "Wrote"
            var lines = [
                "\(verb) \(pages.count) DocC page(s) "
                    + "(\(properties.count) verified propert\(properties.count == 1 ? "y" : "ies")) "
                    + "→ \(outputDir.path)",
            ]
            for page in pages { lines.append("  \(page.fileName)") }
            return lines.joined(separator: "\n")
        }

        /// Walk up from `directory` to `Package.swift`, then the conventional
        /// index path beneath it. `nil` when no package root or no index.
        private static func resolveIndexPath(startingFrom directory: URL) -> URL? {
            let fileSystem = DefaultFileSystemReader()
            var current = directory.standardizedFileURL
            while true {
                let manifest = current.appendingPathComponent("Package.swift")
                if fileSystem.fileExists(atPath: manifest.path) {
                    let path = current.appendingPathComponent(IndexStore.conventionalRelativePath)
                    return fileSystem.fileExists(atPath: path.path) ? path : nil
                }
                let parent = current.deletingLastPathComponent().standardizedFileURL
                if parent == current { return nil }
                current = parent
            }
        }
    }
}
