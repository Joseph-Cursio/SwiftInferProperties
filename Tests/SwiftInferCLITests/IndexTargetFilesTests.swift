import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// #747 — which target a row belongs to when the files aren't one directory for each target.
@Suite("Index — targets that share files, or hold tests")
struct IndexTargetFilesTests {

    private typealias Package = IndexTargetPackage

    private static let names = "enum Names { static func normalized(_ name: String) -> String { name.lowercased() } }\n"

    private func targets(_ index: IndexStore.Index) -> [String?] {
        index.entries
            .filter { $0.templateName == "idempotence" && $0.primaryFunctionName.hasPrefix("normalized") }
            .map(\.target)
    }

    private func link(_ link: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(
            at: link.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
    }

    @Test("two targets that share a file through a symlink each keep a row")
    func aLinkedFileHasARowForEachTarget() throws {
        let package = try Package(["A": ["Names.swift": Self.names]])
        try link(package.file("B", "Names.swift"), to: package.file("A", "Names.swift"))
        try package.index("A")
        #expect(targets(try package.index("B").index) == ["A", "B"])
        #expect(targets(try package.index().index) == ["A", "B"])
        #expect(targets(try package.index("A", fresh: true).index) == ["A", "B"])
    }

    @Test("two targets that are links to one directory each keep a row", arguments: [true, false])
    func aLinkedDirectoryHasARowForEachTarget(isInPackage: Bool) throws {
        let package = try Package([:])
        let outside = try Package(["Shared": ["Names.swift": Self.names]])
        var shared = outside.file("Shared", "Names.swift").deletingLastPathComponent()
        if isInPackage {
            let inside = package.root.appendingPathComponent("shared")
            try FileManager.default.copyItem(at: shared, to: inside)
            shared = inside
        }
        for name in ["A", "B"] {
            try link(package.root.appendingPathComponent("Sources/\(name)"), to: shared)
        }
        try package.index("A")
        #expect(targets(try package.index("B").index) == ["A", "B"])
        #expect(targets(try package.index("A", fresh: true).index) == ["A", "B"])
    }

    @Test("--fresh keeps the rows of a test target whose files the run only read for tests")
    func freshKeepsATestTargetsRows() throws {
        let package = try Package(["A": ["Empty.swift": "enum Empty {}\n"]])
        let helper = package.root.appendingPathComponent("Tests/ATests/Helper.swift")
        try FileManager.default.createDirectory(
            at: helper.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(Self.names.utf8).write(to: helper)
        try package.index("A")
        let path = IndexStore.defaultPath(for: package.root)
        var stored = IndexStore.load(from: path, nowTimestamp: Package.earlier).index
        stored.entries = [Package.row("0x01", "ATests", at: helper.path + ":1")]
        try IndexStore.save(stored, to: path)
        #expect(targets(try package.index("A", fresh: true).index) == ["ATests"])
    }

    @Test("--fresh keeps a law it found again without a target")
    func freshKeepsALawFoundWithoutATarget() throws {
        let package = try Package(["A": ["Names.swift": Self.names]])
        let index = IndexStore.Index(
            updatedAt: Package.earlier,
            entries: [Package.row("0x01", "A", at: package.file("A", "Names.swift").path + ":1")]
        )
        let context = SwiftInferCommand.Index.SurfaceContext(
            package.inputs("A"), packageRoot: package.root, testDirectories: [], diagnostics: Package.SilentDiag()
        )
        func kept(_ found: [SemanticIndexEntry]) -> Int {
            SwiftInferCommand.Index.droppingUnfound(index, algebraic: found, interaction: nil, context: context)
                .entries.count
        }
        #expect(kept([Package.row("0x01", nil, at: "/t.swift:1")]) == 1)
        #expect(kept([]) == 0)
    }

    private static let reducer = """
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

    @Test("a reducer found twice in one target is one row")
    func aReducerFoundTwiceIsOneRow() throws {
        let other = "enum Other { struct CounterState { var count = 0 }; enum CounterAction { case reset } }\n"
        let package = try Package(["A": ["Counter.swift": Self.reducer, "Other.swift": other]])
        for _ in 0 ..< 2 {
            let rows = try package.index("A").index.interactionEntries
            #expect(!rows.isEmpty)
            #expect(Set(rows.map(\.identityHash)).count == rows.count)
        }
    }

    // MARK: - Targets placed by the manifest

    @Test("a target renamed over the same directory keeps its rows, and --fresh its reducer's")
    func aTargetRenamedInPlaceKeepsItsRows() throws {
        let package = try Package(["Old": ["Names.swift": Self.names, "Counter.swift": Self.reducer]])
        try package.index("Old")
        try package.rewriteIndex()
        // The manifest is read once per root, so a new one needs the package to be elsewhere.
        try package.move()
        try package.writeManifest(#".target(name: "New", path: "Sources/Old")"#)
        for fresh in [false, true] {
            let index = try package.index("New", in: "Sources/Old", fresh: fresh).index
            #expect(targets(index) == ["New"])
            #expect(index.entries.allSatisfy { $0.firstSeenAt == Package.earlier })
            #expect(!index.interactionEntries.isEmpty)
        }
    }

    @Test("a target spelled as a path is recorded by its name")
    func aSpellingIsNotATarget() throws {
        let package = try Package(["A": ["Names.swift": Self.names]])
        for spelling in ["A", "A/", "./A"] {
            #expect(targets(try package.index(spelling).index) == ["A"])
        }
    }

    @Test("--fresh on a test target keeps a law that its tests state, when only another target's run reads those")
    func freshKeepsALawItDidNotLookFor() throws {
        let package = try Package(["A": ["Names.swift": Self.names]])
        try package.write(Self.squashTest, to: "../Tests/ATests", "SquashTests.swift")
        for (target, directory) in [("A", "Sources/A"), ("ATests", "Tests/ATests")] {
            let index = try package.index(target, in: directory, fresh: true).index
            #expect(index.entries.contains { $0.location.contains("SquashTests.swift") }, "after \(target)")
        }
    }

    private static let squashTest = """
    import XCTest
    final class SquashTests: XCTestCase {
        func testSquashTwice() {
            let text = "A"
            let once = squash(text)
            let twice = squash(once)
            XCTAssertEqual(once, twice)
        }
    }

    """

    @Test("a renamed test target keeps its rows")
    func aRenamedTestTargetKeepsItsRows() throws {
        let package = try Package([:])
        try package.write(Self.names, to: "../Tests/OldTests", "Names.swift")
        try package.index("OldTests", in: "Tests/OldTests")
        try package.rewriteIndex()
        try package.move()
        try package.writeManifest(#".testTarget(name: "NewTests", path: "Tests/OldTests")"#)
        let index = try package.index("NewTests", in: "Tests/OldTests").index
        #expect(targets(index) == ["NewTests"])
        #expect(index.entries.allSatisfy { $0.firstSeenAt == Package.earlier })
    }

    @Test("a law read from a test keeps one row, whichever target is indexed")
    func aLawOfATestIsOneRow() throws {
        let package = try Package([:])
        try package.writeManifest(#"""
        .target(name: "Net", path: "Modules/Net"),
        .testTarget(name: "NetTests", dependencies: ["Net"], path: "Tests/Net")
        """#)
        // `squash` isn't here, or the law's row would name this file and not the test's.
        try package.write(Self.names, to: "../Modules/Net", "Names.swift")
        try package.write(Self.squashTest, to: "../Tests/Net", "SquashTests.swift")
        var counts: [Int] = []
        for (target, directory) in [("Net", "Modules/Net"), ("NetTests", "Tests/Net")] + [("Net", "Modules/Net")] {
            for fresh in [false, true] {
                let index = try package.index(target, in: directory, fresh: fresh).index
                let ofTests = index.entries.filter { $0.location.contains("SquashTests.swift") }
                #expect(Set(ofTests.map(\.identityHash)).count == ofTests.count)
                counts.append(ofTests.count)
            }
        }
        #expect(counts.allSatisfy { $0 > 0 }, "\(counts)")
    }

    @Test("--fresh drops a reducer's rows with its file, also where reducers aren't looked for")
    func freshDropsAGoneReducer() throws {
        let package = try Package(["A": ["Counter.swift": Self.reducer]])
        #expect(try !package.index("A").index.interactionEntries.isEmpty)
        try package.move()
        try package.writeManifest(#".target(name: "A", path: "Modules/A")"#)
        try FileManager.default.createDirectory(
            at: package.root.appendingPathComponent("Modules"), withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(
            at: package.root.appendingPathComponent("Sources/A"), to: package.root.appendingPathComponent("Modules/A")
        )
        #expect(try package.index("A", in: "Modules/A", fresh: true).index.interactionEntries.isEmpty)
    }

    @Test("a target indexed by its directory's name is recorded by its own", arguments: [true, false], [true, false])
    func aDirectorysNameIsNotATarget(isOwnNameFirst: Bool, isLink: Bool) throws {
        let package = try Package([isLink ? "../lib" : "System": ["Names.swift": Self.names]])
        if isLink {
            let sources = package.root.appendingPathComponent("Sources")
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try link(sources.appendingPathComponent("System"), to: package.root.appendingPathComponent("lib"))
        }
        // However it is spaced.
        try package.writeManifest(#".target(name:"SystemPackage",path:"Sources/System")"#)
        for name in isOwnNameFirst ? ["SystemPackage", "System"] : ["System", "SystemPackage"] {
            #expect(targets(try package.index(name, in: "Sources/System").index) == ["SystemPackage"])
        }
    }

    @Test("--fresh drops a removed function's row though Tests has a directory of the target's name")
    func freshReadsTheManifestBeforeTests() throws {
        let package = try Package([:])
        try package.writeManifest(
            #".target(name: "Net", path: "Modules/Net"), .testTarget(name: "NetTests", path: "Tests/Net")"#
        )
        for (path, source) in [("Modules/Net/Names.swift", Self.names), ("Tests/Net/T.swift", "enum T {}\n")] {
            let file = package.root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(source.utf8).write(to: file)
        }
        #expect(targets(try package.index("Net", in: "Modules/Net").index) == ["Net"])
        try Data("enum Empty {}\n".utf8).write(to: package.root.appendingPathComponent("Modules/Net/Names.swift"))
        #expect(targets(try package.index("Net", in: "Modules/Net", fresh: true).index).isEmpty)
    }
}
