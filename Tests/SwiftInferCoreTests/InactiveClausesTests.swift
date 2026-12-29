import Foundation
@testable import SwiftInferCore
import Testing

/// Row 74: a declaration in an `#if` branch the build does not compile is not scanned — and one whose
/// condition cannot be decided is. `docs/plans/inactive-if-config-scope.md`.
@Suite("Inactive #if clauses are not scanned")
struct InactiveClausesTests {

    // MARK: - The manifest reader

    @Test("a top-level define is set; a commented-out one and an unnamed one are not")
    func topLevelDefines() {
        let conditions = ManifestConditions.read(manifest: """
            let settings: [SwiftSetting] = [
                .define("SQLITE_ENABLE_FTS5"),
            //  .define("COLLECTIONS_INTERNAL_CHECKS"),
                .unsafeFlags(["-DFROM_FLAG"]),
            ]
            """)
        #expect(conditions.state(of: "SQLITE_ENABLE_FTS5") == .set)
        #expect(conditions.state(of: "FROM_FLAG") == .set)
        #expect(conditions.state(of: "COLLECTIONS_INTERNAL_CHECKS") == .unset)
        #expect(conditions.state(of: "FOUNDATION_FRAMEWORK") == .unset)
    }

    @Test("a name that isn't written out may be any name", arguments: [
        ".define(preview)", ".unsafeFlags(flags)", ".unsafeFlags([\"-DBASE\", flag])",
        ".unsafeFlags([\"-D\", \"BASE\"])",
    ])
    func unreadableDefines(setting: String) {
        let conditions = ManifestConditions.read(manifest: "let settings = [\(setting), .define(\"KNOWN\")]")
        #expect(conditions.state(of: "KNOWN") == .set)
        #expect(conditions.state(of: "PREVIEW") == .undecided)
    }

    @Test("SwiftPM sets SWIFT_PACKAGE in every package it builds")
    func swiftPackage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swift-package-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("F.swift")
        let code = "#if SWIFT_PACKAGE\nfunc packaged() {}\n#else\nfunc framework() {}\n#endif"
        try code.write(to: file, atomically: true, encoding: .utf8)
        try "let package = Package(name: \"P\")".write(
            to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8
        )
        #expect(try FunctionScanner.scan(file: file).map(\.name) == ["packaged"])
    }

    @Test("platform, configuration and branch gates on a define")
    func gatedDefines() {
        let conditions = ManifestConditions.read(manifest: """
            let a: [SwiftSetting] = [
                .define("DATA_LEGACY_ABI", .when(platforms: [.macOS, .iOS])),
                .define("_GNU_SOURCE", .when(platforms: [.linux, .wasi])),
                .define("RELEASE_ONLY", .when(configuration: .release)),
            ]
            if ProcessInfo.processInfo.environment["X"] != nil {
                swiftSettings.append(.define("SQLITE_ENABLE_PREUPDATE_HOOK"))
            }
            """)
        #expect(conditions.state(of: "DATA_LEGACY_ABI") == .set)
        #expect(conditions.state(of: "_GNU_SOURCE") == .unset)
        #expect(conditions.state(of: "RELEASE_ONLY") == .unset)
        #expect(conditions.state(of: "SQLITE_ENABLE_PREUPDATE_HOOK") == .undecided)
    }

    @Test("default traits are set, closed over their own enabledTraits; other traits are not")
    func traits() {
        let conditions = ManifestConditions.read(manifest: """
            let traits: Set<Trait> = [
                .default(enabledTraits: [
                    "Base",
            //      "UnstableSortedCollections",
                ]),
                .trait(name: "Base", enabledTraits: ["Implied"]),
                .trait(name: "Implied"),
                .trait(name: "UnstableSortedCollections"),
            ]
            """)
        #expect(conditions.state(of: "Base") == .set)
        #expect(conditions.state(of: "Implied") == .set)
        #expect(conditions.state(of: "UnstableSortedCollections") == .unset)
        for setting in [".default(enabledTraits: defaults)", ".trait(name: \"Base\", enabledTraits: [implied])"] {
            #expect(ManifestConditions.read(manifest: "let traits = [\(setting)]").state(of: "Fancy") == .undecided)
        }
    }

    // MARK: - Scanning

    private static let source = """
        #if UnstableSortedCollections
        public func sortedOnly(_ value: Int) -> Int { value }
        #endif
        #if os(Linux)
        public func linuxOnly(_ value: Int) -> Int { value }
        #else
        public func hostOnly(_ value: Int) -> Int { value }
        #endif
        #if canImport(Glibc)
        public func maybeGlibc(_ value: Int) -> Int { value }
        #else
        public func maybeNotGlibc(_ value: Int) -> Int { value }
        #endif
        public struct Heap {
            #if COLLECTIONS_INTERNAL_CHECKS
            func checkInvariants() { precondition(false) }
            #else
            func checkInvariants() {}
            #endif
        }
        """

    private func scannedNames(file: String) -> Set<String> {
        let corpus = FunctionScanner.scanCorpus(source: Self.source, file: file)
        return Set(corpus.summaries.map(\.name))
    }

    /// `f` is scanned unless the condition is false whatever the tool can't know turns out to be.
    @Test("a condition is false only if no answer to its unknowns makes it true", arguments: [
        ("canImport(AppKit) && !canImport(UIKit)", true), ("compiler(>=6.0) && compiler(<7)", true),
        ("swift(>=6.4) && swift(<6.5)", true), ("canImport(A) && !FLAG", true), ("!(FLAG || canImport(A))", true),
        ("FLAG || os(Linux) && canImport(A)", true), ("(FLAG || canImport(A)) && os(Linux)", false),
        ("canImport(A) && os(Linux)", false), ("!os(macOS) || os(Windows)", false), ("false", false),
        ("!(canImport(A) || os(macOS))", false), ("os(macOS) && !os(Linux)", true),
        ("targetEnvironment(simulator)", false), ("DEBUG && !arch(x86_64)", true),
    ])
    func undecidedConditions(condition: String, isScanned: Bool) {
        let functions = FunctionScanner.scan(source: "#if \(condition)\nfunc f() {}\n#endif", file: "F.swift")
        #expect(functions.isEmpty != isScanned)
    }

    @Test("a clause is judged by the ones before it, and by its own condition inside an undecided one", arguments: [
        ("#if os(macOS)\nfunc a() {}\n#elseif FLAG\nfunc b() {}\n#else\nfunc c() {}\n#endif", ["a"]),
        ("#if FLAG\nfunc a() {}\n#elseif canImport(X)\nfunc b() {}\n#else\nfunc c() {}\n#endif", ["a", "b", "c"]),
        ("#if FLAG\nfunc a() {}\n#elseif os(macOS)\nfunc b() {}\n#else\nfunc c() {}\n#endif", ["a", "b"]),
        ("#if !FLAG\n#if os(Windows)\nfunc a() {}\n#else\nfunc b() {}\n#endif\n#endif", ["b"]),
    ])
    func clausesInOrder(source: String, names: [String]) {
        #expect(FunctionScanner.scan(source: source, file: "F.swift").map(\.name) == names)
    }

    @Test("an in-memory fixture: host conditions decide, custom conditions stay unknown")
    func withoutManifest() {
        let names = scannedNames(file: "Fixture.swift")
        #expect(!names.contains("linuxOnly"))
        #expect(names.isSuperset(of: ["hostOnly", "maybeGlibc", "maybeNotGlibc", "sortedOnly"]))
    }

    @Test("on disk under a manifest: undefined custom conditions drop their branch, and so does the trap")
    func withManifest() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("InactiveClausesTests-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/Target")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "P", traits: [.default(enabledTraits: [])], targets: [.target(name: "Target")])
            """.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let file = sources.appendingPathComponent("File.swift")
        try Self.source.write(to: file, atomically: true, encoding: .utf8)

        let corpus = try FunctionScanner.scanCorpus(file: file)
        let names = Set(corpus.summaries.map(\.name))
        #expect(!names.contains("sortedOnly"))
        #expect(names.isSuperset(of: ["hostOnly", "maybeGlibc", "maybeNotGlibc"]))
        #expect(!corpus.trappingFunctions.contains("Heap.checkInvariants"))
    }
}
