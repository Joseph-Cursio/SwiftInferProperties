import Foundation
@testable import SwiftInferCLI
import SwiftInferCore

/// A package whose targets each have the given files, removed when the test ends.
final class IndexTargetPackage {
    static let earlier = "2026-01-01T00:00:00Z"

    private(set) var root: URL

    init(_ targets: [String: [String: String]]) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("IndexTargets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        for (target, files) in targets {
            for (name, source) in files { try write(source, to: target, name) }
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func file(_ target: String, _ name: String) -> URL {
        root.appendingPathComponent("Sources/\(target)/\(name)")
    }

    func write(_ source: String, to target: String, _ name: String) throws {
        let destination = file(target, name)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(source.utf8).write(to: destination)
    }

    func writeManifest(_ targets: String) throws {
        try Data("""
        // swift-tools-version: 6.1
        import PackageDescription
        let package = Package(name: "P", targets: [\(targets)])

        """.utf8).write(to: root.appendingPathComponent("Package.swift"))
    }

    /// Renames the package's folder, so the index's absolute paths name files that aren't there.
    func move() throws {
        let destination = root.appendingPathExtension("moved")
        try FileManager.default.moveItem(at: root, to: destination)
        root = destination
    }

    /// `index --target`, or with no target verify's scan of all of `Sources/`.
    @discardableResult
    func index(
        _ target: String? = nil, in directory: String? = nil, fresh: Bool = false
    ) throws -> (index: IndexStore.Index, summary: String) {
        try SwiftInferCommand.Index.performIndex(
            inputs(target, in: directory, fresh: fresh), diagnostics: SilentDiag()
        )
    }

    func inputs(_ target: String?, in directory: String? = nil, fresh: Bool = false) -> IndexInputs {
        let conventional = target.map { "Sources/\($0)" } ?? "Sources"
        return IndexInputs(
            scanDirectory: root.appendingPathComponent(directory ?? conventional),
            includePossible: true,
            explicitVocabularyPath: nil,
            explicitConfigPath: nil,
            explicitTestDirPath: nil,
            packsOverride: nil,
            dryRun: false,
            targetName: target,
            workingDirectory: target == nil ? nil : root,
            fresh: fresh
        )
    }

    /// Backdates every row, and changes it as `edit` says.
    func rewriteIndex(_ edit: (inout SemanticIndexEntry) -> Void = { _ in /* only backdate */ }) throws {
        let path = IndexStore.defaultPath(for: root)
        var stored = IndexStore.load(from: path, nowTimestamp: Self.earlier).index
        stored.entries = stored.entries.map(Self.backdated)
        for position in stored.entries.indices { edit(&stored.entries[position]) }
        try IndexStore.save(stored, to: path)
    }

    private static func backdated(_ entry: SemanticIndexEntry) -> SemanticIndexEntry {
        row(
            entry.identityHash, entry.target, at: entry.location,
            name: entry.primaryFunctionName, template: entry.templateName, seen: earlier
        )
    }

    static func row(
        _ hash: String,
        _ target: String?,
        at location: String,
        name: String = "normalized(_:)",
        template: String = "idempotence",
        body: String? = nil,
        seen: String = "2026-05-01T00:00:00Z"
    ) -> SemanticIndexEntry {
        SemanticIndexEntry(
            identityHash: hash,
            templateName: template,
            score: 90,
            tier: "Strong",
            primaryFunctionName: name,
            location: location,
            firstSeenAt: seen,
            lastSeenAt: seen,
            typeName: "Names",
            subjectFingerprint: body,
            target: target
        )
    }

    struct SilentDiag: DiagnosticOutput {
        func writeDiagnostic(_: String) { /* not read here */ }
    }
}
