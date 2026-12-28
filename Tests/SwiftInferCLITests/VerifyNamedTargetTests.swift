import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// #747 — which row `verify --target` takes. Evidence is recorded for the row, and the code that runs
/// is the named module's, so the two must be about one function.
@Suite("Verify — the row a named target gets")
struct VerifyNamedTargetTests {

    private typealias Package = IndexTargetPackage

    private static let names = """
    public enum Names { public static func normalized(_ name: String) -> String { name } }

    """

    private func find(
        _ target: String?, in rows: [SemanticIndexEntry], of package: Package
    ) throws -> VerifyHarness.LookupResult {
        try VerifyHarness.lookupSuggestion(
            hashPrefix: rows.first?.identityHash ?? "",
            in: IndexStore.Index(updatedAt: Package.earlier, entries: rows),
            target: target,
            locations: IndexedLocations(packageRoot: package.root)
        )
    }

    @Test("a target gets its own row, also when the row names none, an old name or its module")
    func aTargetGetsItsOwnRow() throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names]])
        let rows = try indexed(["A", "B"], of: package)
        let (older, newer) = (try #require(rows.first), try #require(rows.last))
        #expect([older.target, newer.target] == ["A", "B"])
        func named(_ target: String?) -> SemanticIndexEntry {
            var row = older
            row.target = target
            row.lastSeenAt = Package.earlier
            return row
        }
        #expect(try find("A", in: [named(nil), newer], of: package).entry == named(nil))
        #expect(try find("B", in: [named(nil), newer], of: package).entry == newer)
        #expect(try find("A", in: [named("Old")], of: package).warnings.isEmpty)
        try package.write(Self.names, to: "my-core", "Names.swift")
        #expect(try find("my_core", in: [named("my-core"), newer], of: package).entry == named("my-core"))
        let warnings = try find(nil, in: [named("my-core"), newer], of: package).warnings
        #expect(warnings.first?.contains("--target my_core`") == true)
    }

    /// The rows of the law that `Names.normalized` states, from indexing each of `targets`.
    private func indexed(_ targets: [String], of package: Package) throws -> [SemanticIndexEntry] {
        for target in targets { try package.index(target) }
        let index = IndexStore.load(from: IndexStore.defaultPath(for: package.root), nowTimestamp: Package.earlier)
        return index.index.entries.filter {
            $0.templateName == "idempotence" && $0.primaryFunctionName == "normalized(_:)"
        }
    }

    @Test("a target that states the law itself never gets another target's row")
    func aTargetWithItsOwnCopyIsRefused() throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names]])
        let rows = try indexed(["B"], of: package)
        let error = #expect(throws: VerifyError.self) { try find("A", in: rows, of: package) }
        #expect(error?.description.contains("in target 'A', only in B") == true)
        // What the message says to do.
        #expect(try find("A", in: indexed(["A"], of: package), of: package).entry.target == "A")
    }

    @Test("a module that re-exports the row's own can be named, whatever else it declares", arguments: [
        "", "func use(_ text: String) { let normalized = Names.normalized(text); print(normalized) }\n",
        "// func normalized(_:) is in Core\n", "struct Tag { func normalized() -> Tag { self } }\n",
        "extension Names { static func normalized(_ number: Int) -> Int { number } }\n",
    ])
    func anUmbrellaGetsTheRow(code: String) throws {
        let package = try Package([
            "Core": ["Names.swift": Self.names], "Umbrella": ["u.swift": "@_exported import Core\n" + code],
        ])
        let found = try find("Umbrella", in: indexed(["Core"], of: package), of: package)
        #expect(found.entry.target == "Core")
        #expect(found.warnings == [
            "Umbrella has no row for \(found.entry.identityHash). Using the one in Core, imported through Umbrella.",
        ])
    }

    @Test("a module whose directory holds the row's own target can be named")
    func anUmbrellaAroundTheTargetGetsTheRow() throws {
        let package = try Package([
            "Umbrella/Core": ["Names.swift": Self.names], "Umbrella": ["u.swift": "@_exported import Core\n"],
        ])
        try package.writeManifest("""
        .target(name: "Core", path: "Sources/Umbrella/Core"),
        .target(name: "Umbrella", dependencies: ["Core"], exclude: ["Core"])
        """)
        try package.index("Core", in: "Sources/Umbrella/Core")
        #expect(try find("Umbrella", in: indexed([], of: package), of: package).entry.target == "Core")
    }

    @Test("of several rows a module gets the one whose module it re-exports, or none")
    func anUmbrellaGetsTheReexportedRow() throws {
        let package = try Package([
            "A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names],
            "my-umbrella": ["u.swift": "@_exported import A\n"], "Other": ["o.swift": "import Foundation\n"],
        ])
        // It is built with both, and re-exports one.
        try package.writeManifest("""
        .target(name: "A"), .target(name: "B"), .target(name: "Other"),
        .target(name: "my-umbrella", dependencies: ["A", "B"])
        """)
        let rows = try indexed(["A", "B"], of: package)
        #expect(rows.count == 2)
        #expect(try find("my_umbrella", in: rows, of: package).entry.target == "A")
        #expect(throws: VerifyError.self) { try find("Other", in: rows, of: package) }
    }

    @Test("a refusal advises indexing only a target that states the law")
    func aRefusalAdvisesWhatHelps() throws {
        let package = try Package([
            "A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names], "Other": ["o.swift": "enum O {}\n"],
        ])
        let rows = try indexed(["A", "B"], of: package)
        for target in ["Other", "AProduct"] {
            let error = #expect(throws: VerifyError.self) { try find(target, in: rows, of: package) }
            #expect(error?.description.contains("index --target") == false)
        }
    }

    @Test("a target whose copy of the function states no law can be named")
    func aCopyThatStatesNoLawIsNoDeadEnd() throws {
        let impure = """
        public enum Names { public static func normalized(_ name: String) -> String { print(name); return name } }

        """
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Names.swift": impure]])
        #expect(try find("B", in: indexed(["A"], of: package), of: package).warnings.count == 1)
    }

    @Test("a row whose function is gone from its target is neither offered nor used", arguments: [true, false])
    func aGoneFunctionsRowIsHistory(isFileGone: Bool) throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names]])
        try package.index("B")
        try package.rewriteIndex()
        if isFileGone { try FileManager.default.removeItem(at: package.file("B", "Names.swift")) }
        try package.write("@_exported import A\n", to: "B", isFileGone ? "b.swift" : "Names.swift")
        // Not `index("A")`, which takes over the row of a file that is gone.
        var rows = try indexed(["A"], of: package)
        if isFileGone {
            var gone = try #require(rows.first)
            gone.target = "B"
            gone.location = package.file("B", "Names.swift").path + ":1"
            rows.append(gone)
        }
        #expect(rows.count == 2)
        #expect(try find(nil, in: rows, of: package).warnings.isEmpty)
        #expect(try find("B", in: rows, of: package).entry.target == "A")
    }
}
