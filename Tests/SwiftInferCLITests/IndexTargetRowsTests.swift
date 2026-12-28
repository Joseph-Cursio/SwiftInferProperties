import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// #747 — two targets that each declare one function share its identity hash, and each has a row.
@Suite("Index — a row for each target")
struct IndexTargetRowsTests {

    private typealias Package = IndexTargetPackage

    private static let names = "enum Names { static func normalized(_ name: String) -> String { name.lowercased() } }\n"
    private static let sorted = "enum Lists { static func sorted(_ list: [Int]) -> [Int] { list.sorted() } }\n"

    private func rows(_ index: IndexStore.Index, named name: String = "normalized") -> [SemanticIndexEntry] {
        index.entries.filter { $0.templateName == "idempotence" && $0.primaryFunctionName.hasPrefix(name) }
    }

    // MARK: - Indexing

    @Test("indexing one target leaves the other's row alone")
    func eachTargetKeepsItsRow() throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names]])
        try package.index("A")
        let (index, summary) = try package.index("B")
        #expect(rows(index).map(\.target) == ["A", "B"])
        #expect(Set(rows(index).map(\.identityHash)).count == 1)
        #expect(rows(index).map { $0.location.contains("/Sources/\($0.target ?? "?")/") } == [true, true])
        #expect(summary.contains("(1 new, 0 updated; total entries 2)"))
        #expect(try package.index("A").summary.contains("(0 new, 1 updated; total entries 2)"))
    }

    @Test("a scan of all of Sources refreshes both targets' rows")
    func aWholeScanFindsBothCopies() throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names]])
        #expect(rows(try package.index().index).map(\.target) == ["A", "B"])
        try package.write("\n\n" + Self.names, to: "B", "Names.swift")
        let moved = rows(try package.index().index)
        #expect(moved.map(\.target) == ["A", "B"])
        #expect(moved.map { $0.location.contains(".swift:3") } == [false, true])
    }

    @Test("a function that moved to another target takes its row along")
    func aMovedFunctionKeepsItsHistory() throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Lists.swift": Self.sorted]])
        try package.index("A")
        try package.rewriteIndex()
        try FileManager.default.moveItem(at: package.file("A", "Names.swift"), to: package.file("B", "Names.swift"))
        let found = rows(try package.index("B").index)
        #expect(found.map(\.target) == ["B"])
        #expect(found.map(\.firstSeenAt) == [Package.earlier])
    }

    @Test("a row from before targets were recorded belongs to the target its file is in")
    func anOldRowFindsItsTarget() throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Names.swift": Self.names]])
        try package.index("B")
        try package.rewriteIndex { $0.target = nil }
        #expect(rows(try package.index("A").index).count == 2)
        let found = rows(try package.index("B").index)
        #expect(found.map(\.target) == ["A", "B"])
        #expect(found.map { $0.firstSeenAt == Package.earlier } == [false, true])
    }

    // MARK: - --fresh

    @Test("--fresh drops the target's rows that the run didn't find, and only those")
    func freshDropsWhatIsGone() throws {
        let both = ["Names.swift": Self.names, "Lists.swift": Self.sorted]
        let package = try Package(["A": both, "B": both])
        try package.index("A")
        try package.index("B")
        try package.rewriteIndex()
        try package.write("enum Lists {}\n", to: "A", "Lists.swift")

        #expect(rows(try package.index("A").index, named: "sorted").map(\.target) == ["A", "B"], "kept as history")
        let (index, summary) = try package.index("A", fresh: true)
        #expect(rows(index, named: "sorted").map(\.target) == ["B"])
        #expect(rows(index).map(\.target) == ["A", "B"])
        #expect(rows(index).map(\.firstSeenAt) == [Package.earlier, Package.earlier])
        #expect(summary.contains("0 new, 1 updated, 2 dropped; total"))
    }

    @Test("--fresh drops another target's row only when its file is gone")
    func freshDropsRowsOfDeletedFiles() throws {
        let package = try Package(["A": ["Names.swift": Self.names], "B": ["Lists.swift": Self.sorted]])
        try package.index("A")
        try package.index("B")
        #expect(rows(try package.index("A", fresh: true).index, named: "sorted").count == 1)
        try FileManager.default.removeItem(at: package.file("B", "Lists.swift"))
        #expect(rows(try package.index("A", fresh: true).index, named: "sorted").isEmpty)
    }

    @Test("a reducer's invariants record their target, and --fresh drops the ones that are gone")
    func interactionRowsHaveTargets() throws {
        let reducer = """
        struct CounterState { var count = 0; var isOpen = false }
        enum CounterAction { case dismiss, reset, increment }
        func reduce(state: CounterState, action: CounterAction) -> CounterState {
            var next = state
            switch action {
            case .dismiss: next.isOpen = false
            case .reset: next.count = 0
            case .increment: next.count += 1
            }
            return next
        }

        """
        let package = try Package(["A": ["Counter.swift": reducer], "B": ["Counter.swift": reducer]])
        let first = try package.index("A").index.interactionEntries
        try #require(!first.isEmpty)
        let second = try package.index("B").index.interactionEntries
        #expect(second.count == first.count * 2)
        #expect(Set(second.map(\.moduleName)) == ["A", "B"])
        try package.write("enum Empty {}\n", to: "A", "Counter.swift")
        let (index, summary) = try package.index("A", fresh: true)
        #expect(Set(index.interactionEntries.map(\.moduleName)) == ["B"])
        #expect(summary.contains("0 dropped + \(first.count) interaction invariant(s) dropped"))
    }

    @Test("--fresh drops the law of a test that is gone, though its file isn't")
    func freshDropsLawsOfDeletedTests() throws {
        let package = try Package(["A": ["Names.swift": "enum Empty {}\n"]])
        let tests = package.root.appendingPathComponent("Tests/ATests")
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        let file = tests.appendingPathComponent("NamesTests.swift")
        try Data("""
        import XCTest
        final class NamesTests: XCTestCase {
            func testIdempotent() {
                let name = "A"
                let once = squash(name)
                let twice = squash(once)
                XCTAssertEqual(once, twice)
            }
        }

        """.utf8).write(to: file)
        let lifted = try package.index("A").index.entries
        try #require(!lifted.isEmpty)
        #expect(lifted.allSatisfy { $0.target == nil })
        #expect(try package.index("A", fresh: true).index.entries.count == lifted.count)
        try Data("struct Empty {}\n".utf8).write(to: file)
        #expect(try package.index("A", fresh: true).index.entries.isEmpty)
    }

    @Test("the flag reaches the command")
    func freshIsAFlag() throws {
        #expect(try SwiftInferCommand.Index.parse(["--target", "A", "--fresh"]).fresh)
        #expect(try !SwiftInferCommand.Index.parse(["--target", "A"]).fresh)
    }

    // MARK: - Where the files are

    @Test("moving the package doesn't make its other targets' files look gone")
    func aMovedPackageKeepsItsRows() throws {
        let package = try Package([
            "A": ["Names.swift": Self.names],
            "B": ["Names.swift": Self.names, "Lists.swift": Self.sorted],
        ])
        try package.index("B")
        try package.move()
        #expect(rows(try package.index("A").index).map(\.target) == ["A", "B"], "A's law is not B's, moved")
        #expect(rows(try package.index("A", fresh: true).index, named: "sorted").map(\.target) == ["B"])
    }

    @Test("a renamed file keeps its row when another target gained the same law")
    func aRenamedFileKeepsItsRow() throws {
        let package = try Package(["A": ["Lists.swift": Self.sorted], "B": ["Names.swift": Self.names]])
        try package.index()
        try package.rewriteIndex()
        try FileManager.default.moveItem(at: package.file("B", "Names.swift"), to: package.file("B", "Other.swift"))
        try package.write(Self.names, to: "A", "Names.swift")
        let found = rows(try package.index().index)
        #expect(found.map(\.target) == ["A", "B"])
        #expect(found.map { $0.firstSeenAt == Package.earlier } == [false, true])
    }

    @Test("a target reached through a symlink has the name it was indexed by")
    func aSymlinkedTargetHasItsRow() throws {
        let package = try Package(["A": [:], "B": [:]])
        let sources = package.root.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        for name in ["A", "B"] {
            let real = package.root.appendingPathComponent("real\(name)")
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            try Data(Self.names.utf8).write(to: real.appendingPathComponent("Names.swift"))
            try FileManager.default.createSymbolicLink(
                at: sources.appendingPathComponent(name), withDestinationURL: real
            )
        }
        try package.index("A")
        #expect(rows(try package.index("B").index).map(\.target) == ["A", "B"])
    }

    @Test("a renamed target keeps its row, since the file is the same")
    func aRenamedTargetKeepsItsRow() {
        let old = Package.row("0x01", "Old", at: "/Sources/Core/a.swift:1", seen: Package.earlier)
        let index = IndexStore.Index(updatedAt: Package.earlier, entries: [old])
        let merged = IndexStore.upsert(
            [Package.row("0x01", "New", at: "/Sources/Core/a.swift:7")], into: index, at: Package.earlier
        )
        #expect(merged.entries.map(\.target) == ["New"])
        #expect(merged.entries.map(\.firstSeenAt) == [Package.earlier])
    }

    // MARK: - Laws read from tests

    @Test("a law with no file belongs to no target and is one row whichever target is indexed")
    func aLawWithoutAFileIsOneRow() {
        let lifted = Package.row("0x01", nil, at: "(unknown)")
        let stored = [lifted, Package.row("0x01", "A", at: "/a.swift:1")]
        let index = IndexStore.Index(updatedAt: Package.earlier, entries: stored)
        let merged = IndexStore.upsert([lifted], into: index, at: Package.earlier)
        #expect(merged.entries.map(\.target) == [nil, "A"])
    }

    @Test("a file already holding two rows with one hash can be read and merged into")
    func duplicateRowsDoNotTrap() {
        let copies = [Package.row("0x01", "A", at: "/a.swift:1"), Package.row("0x01", "B", at: "/b.swift:1")]
        let index = IndexStore.Index(updatedAt: Package.earlier, entries: copies)
        let merged = IndexStore.upsert([Package.row("0x01", "B", at: "/b.swift:9")], into: index, at: Package.earlier)
        #expect(merged.entries.map(\.location) == ["/a.swift:1", "/b.swift:9"])
    }
}
