import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// `docc` publishes a pass only while it still describes the code. Each test drives the command
/// over a package on disk, then changes the source and drives it again.
@Suite("docc — evidence about code that has changed")
struct DoccStaleEvidenceTests {

    /// The pages `docc` writes for `root`, by file name, into a fresh directory.
    private static func pages(_ root: URL) throws -> [String: String] {
        let output = root.appendingPathComponent("docc-\(UUID().uuidString)")
        try SwiftInferCommand.Docc.parse(["--directory", root.path, "--output", output.path]).run()
        guard FileManager.default.fileExists(atPath: output.path) else { return [:] }
        let files = try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: files.map {
            ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8))
        })
    }

    private static func replace(_ old: String, with new: String, in file: URL) throws {
        let text = try String(contentsOf: file, encoding: .utf8)
        try #require(text.contains(old))
        try text.replacingOccurrences(of: old, with: new).write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: - Interaction surface

    @Test("a view model's invariant goes on the view model's page, until its file changes")
    func viewModelInvariant() throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { root in
            let before = try Self.pages(root)
            #expect(before.keys.sorted() == ["PlayerModel.md"])
            #expect(before["PlayerModel.md"]?.contains("Mutual exclusion") == true)

            try Self.replace(
                "presentedAlert = name", with: "presentedAlert = name; presentedSheet = name",
                in: root.appendingPathComponent("Sources/App/PlayerModel.swift")
            )
            let after = try Self.pages(root)
            #expect(after.isEmpty, "\(after)")
        }
    }

    // MARK: - Algebraic surface

    private static let body = "text.trimmingCharacters(in: .whitespaces)"

    /// A package with one indexed function, `TextTools.normalize`, and a pass measured on it.
    private static func withVerifiedFunction(
        fingerprinted: Bool = true, _ check: (_ root: URL, _ file: URL) throws -> Void
    ) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("docc-fresh-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Sources/App/TextTools.swift")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "// swift-tools-version: 6.1\nimport PackageDescription\nlet package = Package(name: \"P\")"
            .write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try """
        import Foundation
        enum TextTools {
            static func normalize(_ text: String) -> String {
                \(body)
            }
        }
        """.write(to: file, atomically: true, encoding: .utf8)
        let (index, _) = try SwiftInferCommand.Index.performIndex(
            IndexInputs(
                scanDirectory: root.appendingPathComponent("Sources/App"), includePossible: true,
                explicitVocabularyPath: nil, explicitConfigPath: nil, explicitTestDirPath: nil,
                packsOverride: nil, dryRun: false
            ),
            diagnostics: SilentDiagnostics()
        )
        let entry = try #require(index.entries.first { $0.templateName == "idempotence" })
        _ = VerifyEvidenceRecorder.record(
            VerifyEvidence(
                identityHash: VerifyEvidenceRecorder.normalizedIdentityHash(entry.identityHash),
                template: entry.templateName, outcome: .measuredBothPass,
                detail: nil, capturedAt: Date(timeIntervalSince1970: 1_780_000_000), swiftInferVersion: "1.160.0",
                subjectFingerprint: fingerprinted ? entry.evidenceFingerprint : nil
            ),
            packageRoot: root
        )
        try check(root, file)
    }

    @Test("a function's law is published, and still is after an edit elsewhere in its file")
    func unrelatedEdit() throws {
        try Self.withVerifiedFunction { root, file in
            let before = try Self.pages(root)
            #expect(before.keys.sorted() == ["TextTools.md"])
            try Self.replace("enum TextTools {", with: "struct Other {}\n\nenum TextTools {", in: file)
            let after = try Self.pages(root)
            #expect(after.keys.sorted() == ["TextTools.md"])
        }
    }

    @Test("a function's law is left out once its body changes, though the index still has the old one")
    func bodyEdit() throws {
        try Self.withVerifiedFunction { root, file in
            try Self.replace(Self.body, with: "text.uppercased()", in: file)
            let after = try Self.pages(root)
            #expect(after.isEmpty, "\(after)")
        }
    }

    @Test("a law about a function that no longer exists is left out")
    func deletedFunction() throws {
        try Self.withVerifiedFunction { root, file in
            try Self.replace("normalize", with: "tidyUpEverything", in: file)
            let after = try Self.pages(root)
            #expect(after.isEmpty, "\(after)")
        }
    }

    @Test("a pass that didn't record what it was measured on is left out")
    func unfingerprinted() throws {
        try Self.withVerifiedFunction(fingerprinted: false) { root, _ in
            let after = try Self.pages(root)
            #expect(after.isEmpty, "\(after)")
        }
    }

    @Test("docc says which property it left out, and why", arguments: [
        ("text.uppercased()", "a DIFFERENT version of this function's body"),
        ("text + \"!\"", "the current source no longer has this law"),
    ])
    func staleNote(newBody: String, reason: String) throws {
        try Self.withVerifiedFunction { root, file in
            try Self.replace(Self.body, with: newBody, in: file)
            let index = IndexStore.load(from: IndexStore.defaultPath(for: root), nowTimestamp: "").index
            let log = VerifyEvidenceStore.load(startingFrom: root).log
            let current = try CurrentFingerprints.of(
                index, checking: Set(log.records.map(\.identityHash)), packageRoot: root,
                diagnostics: SilentDiagnostics()
            )
            let gate = DoccPageBuilder.gate(log, index: index, currentFingerprints: current)
            let note = SwiftInferCommand.Docc.withheldNote(
                partial: [], stale: DoccPageBuilder.withheld(in: index, notes: gate.stale).map(\.line)
            )
            #expect(note.hasPrefix("Left out 1 property whose pass can't be matched to the current code:"), "\(note)")
            #expect(note.contains("idempotence  TextTools.normalize(_:)  ("), "\(note)")
            #expect(note.contains(reason), "\(note)")
        }
    }

    @Test("a file no known target builds is looked for in Sources, or its folder, or the whole package")
    func scanRoots() throws {
        try Self.withVerifiedFunction { root, _ in
            func roots(for directory: String) -> [String] {
                let file = root.appendingPathComponent(directory + "/Row.swift").resolvingSymlinksInPath().path
                return CurrentFingerprints.SourceLayout(for: [file], packageRoot: root).roots
                    .map { $0.resolvingSymlinksInPath().path }
            }
            func paths(_ names: String...) -> [String] {
                names.map { root.appendingPathComponent($0).resolvingSymlinksInPath().path }
            }
            for directory in ["Sources/Tools", "GRDB/Core"] {
                let url = root.appendingPathComponent(directory)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try "".write(to: url.appendingPathComponent("Row.swift"), atomically: true, encoding: .utf8)
            }
            #expect(roots(for: "Sources/Tools") == paths("Sources"))
            #expect(roots(for: "GRDB/Core") == paths(""), "a manifest that names no target")
            try FileManager.default.removeItem(at: root.appendingPathComponent("Package.swift"))
            #expect(roots(for: "GRDB/Core") == paths("GRDB", "Sources"), "no manifest")
        }
    }

    @Test("a withheld invariant names the file and the command that would measure it again", arguments: [
        (true, "a DIFFERENT version of the file the subject is declared in"),
        (false, "there is no file where the index recorded it"),
    ])
    func interactionNote(edited: Bool, reason: String) throws {
        try PartialPassConsumerTests.withVerifiedPackage(
            actions: PartialPassConsumerTests.everyActionDriven
        ) { root in
            let file = root.appendingPathComponent("Sources/App/PlayerModel.swift")
            if edited {
                try Self.replace("import Observation", with: "import Observation\n// edited", in: file)
            } else {
                try FileManager.default.removeItem(at: file)
            }
            let index = IndexStore.load(from: IndexStore.defaultPath(for: root), nowTimestamp: "").index
            let log = VerifyEvidenceStore.load(startingFrom: root).log
            let current = try CurrentFingerprints.of(
                index, checking: Set(log.records.map(\.identityHash)), packageRoot: root,
                diagnostics: SilentDiagnostics()
            )
            let note = try #require(
                DoccPageBuilder.gate(log, index: index, currentFingerprints: current).stale.values.first
            )
            #expect(note.contains(reason), "\(note)")
            #expect(!edited || note.contains("re-run `swift-infer verify-interaction`"), "\(note)")
            #expect(!note.contains("function"), "\(note)")
        }
    }
}
