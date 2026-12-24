import ArgumentParser
import Foundation
import SwiftInferCore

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
            help: "Override the package root for the index / evidence walk-up."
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
            let directoryURL = URL(fileURLWithPath: directory ?? ".")
            let explicitIndex = indexPath.map { URL(fileURLWithPath: $0) }
            guard let resolvedIndex = explicitIndex ?? Self.resolveIndexPath(startingFrom: directoryURL) else {
                print("No .swiftinfer/index.json found. Run `swift-infer index --target <X>` first.")
                return
            }
            let now = SwiftInferCommand.Index.isoTimestamp(from: Date())
            let indexLoad = IndexStore.load(from: resolvedIndex, nowTimestamp: now)
            let evidenceLoad = VerifyEvidenceStore.load(
                startingFrom: directoryURL,
                explicitPath: evidencePath.map { URL(fileURLWithPath: $0) }
            )
            for warning in indexLoad.warnings + evidenceLoad.warnings {
                FileHandle.standardError.write(Data("warning: \(warning)\n".utf8))
            }

            // Default output is tool-owned (never mutate the source tree).
            let packageRoot = resolvedIndex.deletingLastPathComponent().deletingLastPathComponent()
            let gate = try Self.gate(
                evidenceLoad.log,
                index: indexLoad.index,
                // An `--index-path` elsewhere says nothing about where the source is.
                packageRoot: SwiftInferCommand.Verify.findPackageRoot(startingFrom: directoryURL) ?? packageRoot
            )
            let properties = DoccPageBuilder.verifiedProperties(in: indexLoad.index, verified: gate.verified)
            let pages = DoccPageBuilder.pages(from: properties)

            let outputDir = output.map { URL(fileURLWithPath: $0) }
                ?? packageRoot.appendingPathComponent(".swiftinfer/docc")

            let withheldAny = Self.reportWithheld(gate, index: indexLoad.index, pages: pages, outputDir: outputDir)

            guard !pages.isEmpty else {
                guard !withheldAny else {
                    print("Nothing else is verified, so no pages were written.")
                    return
                }
                print(
                    "No verified properties to document. "
                        + "Run `swift-infer verify --all-from-index` to produce measured evidence, then re-run."
                )
                return
            }

            if dryRun {
                print(Self.summary(properties: properties, pages: pages, outputDir: outputDir, dryRun: true))
                return
            }
            try DoccPageBuilder.write(pages, to: outputDir)
            print(Self.summary(properties: properties, pages: pages, outputDir: outputDir, dryRun: false))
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

        /// Tell the author what was left out, and which old pages still say it. `false` when
        /// nothing was.
        private static func reportWithheld(
            _ gate: DoccPageBuilder.Gate,
            index: IndexStore.Index,
            pages: [DoccPage],
            outputDir: URL
        ) -> Bool {
            let partial = DoccPageBuilder.withheld(in: index, notes: gate.partial)
            let stale = DoccPageBuilder.withheld(in: index, notes: gate.stale)
            let withheld = partial + stale
            guard !withheld.isEmpty else { return false }
            print(withheldNote(partial: partial.map(\.line), stale: stale.map(\.line)))
            for page in stalePages(withheld: withheld.map(\.property), pages: pages, outputDir: outputDir) {
                FileHandle.standardError.write(Data(
                    ("warning: \(page.path) is from an earlier run, and nothing in it would be "
                        + "published now. Delete it.\n").utf8
                ))
            }
            return true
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

        /// Pages `docc` wrote before, about nothing it would document now. A page this run
        /// rewrites isn't stale, and one it didn't write isn't its business.
        static func stalePages(withheld: [DoccProperty], pages: [DoccPage], outputDir: URL) -> [URL] {
            let current = Set(pages.map(\.fileName))
            return DoccPageBuilder.pages(from: withheld)
                .map(\.fileName)
                .filter { !current.contains($0) }
                .map { outputDir.appendingPathComponent($0) }
                .filter {
                    let text = try? String(contentsOf: $0, encoding: .utf8)
                    return text?.contains(DoccPageBuilder.provenanceMarker) == true
                }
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
