import Foundation
import SwiftIfConfig
import SwiftSyntax

private final class ManifestCache: @unchecked Sendable {
    static let shared = ManifestCache()
    private let lock = NSLock()
    private var byPath: [String: ManifestConditions?] = [:]

    func conditions(at path: String) -> ManifestConditions? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = byPath[path] { return cached }
        let read = (try? String(contentsOfFile: path, encoding: .utf8)).map(ManifestConditions.read(manifest:))
        byPath[path] = read
        return read
    }
}

/// A macOS arm64 debug build: what the tool verifies on. Custom conditions come from the manifest; the
/// questions nothing here can decide (`canImport`, `hasFeature`, `hasAttribute`, `compiler(…)`, `swift(…)`,
/// a custom condition with no manifest) are answered `unknown`, and `BuildConditions` asks for both answers.
struct HostBuildConfiguration: BuildConfiguration {
    let conditions: ManifestConditions?
    let unknown: Bool

    init(_ conditions: ManifestConditions?, unknown: Bool) {
        self.conditions = conditions
        self.unknown = unknown
    }

    func isCustomConditionSet(name: String) -> Bool {
        // SwiftPM sets both itself: this is a debug build of a package if there is a manifest.
        if name == "DEBUG" || (name == "SWIFT_PACKAGE" && conditions != nil) { return true }
        return conditions?.state(of: name).isSet(otherwise: unknown) ?? unknown
    }

    func hasFeature(name _: String) -> Bool { unknown }
    func hasAttribute(name _: String) -> Bool { unknown }
    func canImport(importPath _: [(TokenSyntax, String)], version _: CanImportVersion) -> Bool { unknown }
    func isActiveTargetOS(name: String) -> Bool { name == "macOS" }
    func isActiveTargetArchitecture(name: String) -> Bool { name == "arm64" }
    func isActiveTargetEnvironment(name _: String) -> Bool { false }
    func isActiveTargetRuntime(name: String) -> Bool { name == "_ObjC" || name == "_multithreaded" }
    func isActiveTargetPointerAuthentication(name _: String) -> Bool { false }

    var targetPointerBitWidth: Int { 64 }
    var targetAtomicBitWidths: [Int] { [8, 16, 32, 64, 128] }
    var endianness: Endianness { .little }
    /// Unknown too, as the two extremes: pinning the host compiler here would silently misjudge every
    /// `compiler(>=…)` block the day the toolchain moves.
    var languageVersion: VersionTuple { unknown ? VersionTuple(99) : VersionTuple(0) }
    var compilerVersion: VersionTuple { languageVersion }
}

/// The clauses that aren't compiled, each judged by the conditions of its own `#if` alone: the walk that
/// skips a clause never gets to what is inside it.
private final class InactiveClauseCollector: SyntaxVisitor {

    private(set) var inactive: Set<SyntaxIdentifier> = []
    private let conditions: BuildConditions

    init(_ conditions: BuildConditions) {
        self.conditions = conditions
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: IfConfigDeclSyntax) -> SyntaxVisitorContinueKind {
        var isTaken = false
        for clause in node.clauses {
            let state = clause.condition.map(conditions.state(of:)) ?? .set
            if isTaken || state == .unset { inactive.insert(clause.id) }
            isTaken = isTaken || state == .set
        }
        return .visitChildren
    }
}

/// The `#if` clauses of one file that the build does not compile, whatever the unknowns turn out to be.
///
/// `open-threads.md` row 74: `FunctionScanner` walked every branch `.sourceAccurate`, so a declaration in
/// an inactive branch was scanned as live — 138 whole-file rows in `inactive-if-config-census.md`, and
/// two false generator declines in `precondition-helper-hop.md`. A clause is skipped only when its own
/// condition is false, or an earlier one is true, for every answer the unknowns could have:
/// `#if canImport(X) … #else …` keeps both branches; `#if os(Linux)` drops its body on this host.
/// Plan: `docs/plans/inactive-if-config-scope.md`.
///
/// `configuredRegions(in:)` can't say that. It has no unknowns, and evaluating a file with all of them
/// true and then all false finds `canImport(AppKit) && !canImport(UIKit)` false both times.
enum InactiveClauses {

    static func of(_ tree: SourceFileSyntax, conditions: ManifestConditions?) -> Set<SyntaxIdentifier> {
        // A file with no `#if` pays for nothing.
        guard tree.description.contains("#if") else { return [] }
        let collector = InactiveClauseCollector(BuildConditions(conditions))
        collector.walk(tree)
        return collector.inactive
    }

    /// The nearest `Package.swift` above an on-disk `file`, read once per manifest. `nil` when `file` is
    /// not on disk — an in-memory fixture's label must never pick up whatever package the process runs in.
    static func conditions(forFile file: String) -> ManifestConditions? {
        guard file.hasPrefix("/"), FileManager.default.fileExists(atPath: file) else { return nil }
        var directory = URL(fileURLWithPath: file).deletingLastPathComponent()
        while directory.path != "/" {
            let manifest = directory.appendingPathComponent("Package.swift")
            if FileManager.default.fileExists(atPath: manifest.path) {
                return ManifestCache.shared.conditions(at: manifest.path)
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }
}
