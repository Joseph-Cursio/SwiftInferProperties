import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// `docc` checks a pass against the source, so it has to find the source the index is about. Each
/// test drives the command where the first place it would look is wrong.
@Suite("docc — which source a pass is checked against")
struct DoccSourceRootTests {

    static let trims = "text.trimmingCharacters(in: .whitespaces)"

    static func temporary(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("docc-\(name)-\(UUID().uuidString)")
    }

    static func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// A package with one `TextTools.normalize` per entry of `bodies` (file path to body, or to a whole file), and a
    /// pass measured on the one in `target`, which is the only directory indexed. `manifest` is the
    /// text of its targets, needed where they aren't in `Sources`.
    static func withPackage(
        _ bodies: [String: String],
        indexing target: String,
        manifest: String = "",
        template: String = "idempotence",
        _ check: (URL) throws -> Void
    ) throws {
        let root = temporary("root")
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "// swift-tools-version: 6.1\nimport PackageDescription\n"
                + "let package = Package(name: \"P\", targets: [\(manifest)])",
            to: root.appendingPathComponent("Package.swift")
        )
        for (path, body) in bodies {
            try write(
                body.hasPrefix("import") ? body : """
                import Foundation
                enum TextTools {
                    static func normalize(_ text: String) -> String {
                        \(body)
                    }
                }
                """,
                to: root.appendingPathComponent(path)
            )
        }
        let (index, _) = try SwiftInferCommand.Index.performIndex(
            IndexInputs(
                scanDirectory: target.isEmpty ? root : root.appendingPathComponent(target), includePossible: true,
                explicitVocabularyPath: nil, explicitConfigPath: nil, explicitTestDirPath: nil,
                packsOverride: nil, dryRun: false
            ),
            diagnostics: SilentDiagnostics()
        )
        let entry = try #require(index.entries.first { $0.templateName == template })
        _ = VerifyEvidenceRecorder.record(
            VerifyEvidence(
                identityHash: VerifyEvidenceRecorder.normalizedIdentityHash(entry.identityHash),
                template: entry.templateName, outcome: .measuredBothPass,
                detail: nil, capturedAt: Date(timeIntervalSince1970: 1_780_000_000), swiftInferVersion: "1.160.0",
                subjectFingerprint: entry.evidenceFingerprint
            ),
            packageRoot: root
        )
        try check(root)
    }

    static func expectPages(
        _ expected: [String],
        _ arguments: [String],
        _ why: Comment? = nil,
        sourceLocation: Testing.SourceLocation = #_sourceLocation
    ) throws {
        let written = try pages(arguments)
        #expect(written == expected, why, sourceLocation: sourceLocation)
    }

    /// The names of the pages `docc` writes when run with `arguments`.
    private static func pages(_ arguments: [String]) throws -> [String] {
        let output = temporary("out")
        defer { try? FileManager.default.removeItem(at: output) }
        try SwiftInferCommand.Docc.parse(arguments + ["--output", output.path]).run()
        guard FileManager.default.fileExists(atPath: output.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: output.path).sorted()
    }

    @Test("an index named by path is checked against its own package, not the current directory's")
    func indexPathElsewhere() throws {
        try Self.withPackage(["Sources/App/TextTools.swift": Self.trims], indexing: "Sources/App") { root in
            let index = IndexStore.defaultPath(for: root)
            try Self.expectPages(["TextTools.md"], ["--index-path", index.path], "the evidence is beside the index")
            let moved = root.appendingPathComponent("saved-index.json")
            try FileManager.default.copyItem(at: index, to: moved)
            try Self.expectPages(["TextTools.md"], ["--index-path", moved.path])
        }
    }

    /// The law calls `squeeze`, in another target, which then stops being pure.
    @Test("a law is left out once something it calls in another target is impure")
    func impureCallee() throws {
        try Self.withPackage(["Sources/App/TextTools.swift": "squeeze(text)"], indexing: "Sources/App") { root in
            let callee = root.appendingPathComponent("Sources/Tools/Squeeze.swift")
            try Self.write("func squeeze(_ text: String) -> String { text.lowercased() }", to: callee)
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
            try Self.write(
                "import Foundation\nfunc squeeze(_ text: String) -> String { text + UUID().uuidString }", to: callee
            )
            try Self.expectPages([], ["--directory", root.path])
        }
    }

    @Test("two targets in one group folder are told apart too, before and after an edit")
    func sameNameInOneGroup() throws {
        let bodies = [
            "Sources/Group/Alpha/TextTools.swift": "text.uppercased()",
            "Sources/Group/Beta/TextTools.swift": Self.trims,
        ]
        try Self.withPackage(bodies, indexing: "Sources/Group/Beta") { root in
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
            let group = root.appendingPathComponent("Sources/Group")
            let edits = [("Alpha", "text.uppercased()", Self.trims), ("Beta", Self.trims, "text.lowercased()")]
            for (target, old, new) in edits {
                let file = group.appendingPathComponent("\(target)/TextTools.swift")
                let text = try String(contentsOf: file, encoding: .utf8)
                try Self.write(text.replacingOccurrences(of: old, with: new), to: file)
            }
            try Self.expectPages([], ["--directory", root.path], "Alpha now has the body Beta was measured with")
        }
    }

    @Test("a view model in a source file named Package.swift is read from that file")
    func sourceNamedPackage() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { root in
            let app = root.appendingPathComponent("Sources/App")
            try FileManager.default.moveItem(
                at: app.appendingPathComponent("PlayerModel.swift"), to: app.appendingPathComponent("Package.swift")
            )
            let index = IndexStore.defaultPath(for: root)
            let text = try String(contentsOf: index, encoding: .utf8)
            try Self.write(text.replacingOccurrences(of: "PlayerModel.swift", with: "Package.swift"), to: index)
            try Self.expectPages(["PlayerModel.md"], ["--directory", root.path])
        }
    }

    @Test("an index copied up from a checkout inside the package is checked against the package")
    func nestedCheckout() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { original in
            let outer = Self.temporary("outer")
            defer { try? FileManager.default.removeItem(at: outer) }
            try FileManager.default.copyItem(at: original, to: outer)
            let checkout = outer.appendingPathComponent("checkouts/wt")
            try FileManager.default.createDirectory(
                at: checkout.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: original, to: checkout)
            let index = outer.appendingPathComponent(".swiftinfer/index.json")
            let text = try String(contentsOf: index, encoding: .utf8)
            let folder = original.lastPathComponent
            let renamed = "\(outer.lastPathComponent)\\/checkouts\\/wt"
            try Self.write(
                text.replacingOccurrences(of: folder, with: text.contains("\\/") ? renamed
                    : renamed.replacingOccurrences(of: "\\/", with: "/")),
                to: index
            )
            try Self.expectPages(["PlayerModel.md"], ["--directory", outer.path])
            try Self.edit(outer)
            try Self.expectPages([], ["--directory", outer.path])
        }
    }

    @Test("a target that is a symlink into another package is read through the symlink")
    func symlinkedTarget() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { shared in
            let root = Self.temporary("linked")
            defer { try? FileManager.default.removeItem(at: root) }
            try Self.write("// swift-tools-version: 6.1", to: root.appendingPathComponent("Package.swift"))
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true
            )
            try FileManager.default.createSymbolicLink(
                at: root.appendingPathComponent("Sources/Common"),
                withDestinationURL: shared.appendingPathComponent("Sources/App")
            )
            try FileManager.default.copyItem(
                at: shared.appendingPathComponent(".swiftinfer"), to: root.appendingPathComponent(".swiftinfer")
            )
            try Self.expectPages(["PlayerModel.md"], ["--directory", root.path])
        }
    }

    @Test("a target whose sources sit in the package root is found")
    func sourcesInTheRoot() throws {
        try Self.withPackage(["TextTools.swift": Self.trims], indexing: "") { root in
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
        }
    }

    @Test("a package reached by a symlinked path is the one the index names", arguments: ["GRDB/Core", ""])
    func symlinkedRoot(target: String) throws {
        let file = target.isEmpty ? "TextTools.swift" : target + "/TextTools.swift"
        try Self.withPackage([file: Self.trims], indexing: target) { root in
            let link = Self.temporary("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
            defer { try? FileManager.default.removeItem(at: link) }
            try Self.expectPages(["TextTools.md"], ["--directory", link.path])
        }
    }

    @Test("two targets with the same type and function are told apart", arguments: ["App", "Tools"])
    func sameNameInTwoTargets(measured: String) throws {
        let other = measured == "App" ? "Tools" : "App"
        let bodies = [
            "Sources/\(measured)/TextTools.swift": Self.trims,
            "Sources/\(other)/TextTools.swift": "text.uppercased()",
        ]
        try Self.withPackage(bodies, indexing: "Sources/\(measured)") { root in
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
        }
    }

    @Test("a law that moved to another target is still found")
    func movedToAnotherTarget() throws {
        try Self.withPackage(["Sources/App/TextTools.swift": Self.trims], indexing: "Sources/App") { root in
            let sources = root.appendingPathComponent("Sources")
            try FileManager.default.moveItem(
                at: sources.appendingPathComponent("App"), to: sources.appendingPathComponent("Tools")
            )
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
        }
    }

    // MARK: - A copied package

    private static func edit(_ root: URL) throws {
        let file = root.appendingPathComponent("Sources/App/PlayerModel.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        try write(text + "\n// edited\n", to: file)
    }

    @Test("a copied package's view model is checked in the copy, not where the index was taken")
    func copiedPackage() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { original in
            let copy = Self.temporary("copy")
            try FileManager.default.copyItem(at: original, to: copy)
            defer { try? FileManager.default.removeItem(at: copy) }

            try Self.edit(original)
            try Self.expectPages(["PlayerModel.md"], ["--directory", copy.path], "only the original changed")
            try Self.expectPages([], ["--directory", original.path])

            try Self.edit(copy)
            try FileManager.default.removeItem(at: original)
            try Self.expectPages([], ["--directory", copy.path], "the copy changed too")
        }
    }

    @Test("a view model deleted from the copy isn't published from the original")
    func deletedFromTheCopy() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { original in
            let copy = Self.temporary("copy")
            try FileManager.default.copyItem(at: original, to: copy)
            defer { try? FileManager.default.removeItem(at: copy) }
            try FileManager.default.removeItem(at: copy.appendingPathComponent("Sources/App/PlayerModel.swift"))
            try Self.expectPages([], ["--directory", copy.path])
        }
    }
}
