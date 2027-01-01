import ArgumentParser
import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// #881 — `prove-then-show --target B` tests B's rules, and not what the index keeps of other targets.
@Suite("prove-then-show tests the target it is given, and no other")
struct SurveyScopeTests {

    private typealias Package = IndexTargetPackage

    private static func source(_ function: String) -> String {
        "enum Names { static func \(function)(_ name: String) -> String { name.lowercased() } }\n"
    }

    /// The rows a survey of `target` runs, after indexing it as `prove-then-show` does.
    private func surveyed(
        _ target: String, of package: Package, in directory: String? = nil
    ) throws -> [SemanticIndexEntry] {
        let pass = try SwiftInferCommand.Index.runPass(
            package.inputs(target, in: directory), diagnostics: Package.SilentDiag()
        )
        return SwiftInferCommand.Verify.filtered(
            entries: pass.index.entries,
            templateFilter: nil,
            scope: SurveyScope(target: target, found: pass.found, packageRoot: package.root)
        )
    }

    private func functions(_ rows: [SemanticIndexEntry]) -> Set<String> {
        Set(rows.map(\.primaryFunctionName))
    }

    @Test("a target indexed before is left out, and with no scope every row is run")
    func otherTargetsAreLeftOut() throws {
        let package = try Package([
            "A": ["Names.swift": Self.source("normalized")], "B": ["Names.swift": Self.source("canonical")],
        ])
        try package.index("A")
        #expect(functions(try surveyed("B", of: package)) == ["canonical(_:)"])
        let all = try package.index("B").index.entries
        let unscoped = SwiftInferCommand.Verify.filtered(entries: all, templateFilter: nil, scope: nil)
        #expect(functions(unscoped) == ["canonical(_:)", "normalized(_:)"])
    }

    /// An index from before rows recorded a target: the run names the rows it finds again.
    @Test("rows without a target are the surveyed one's only when its run finds them")
    func oldRowsAreTestedOnlyWhenFound() throws {
        let package = try Package([
            "A": ["Names.swift": Self.source("normalized")], "B": ["Names.swift": Self.source("canonical")],
        ])
        try package.index("A")
        try package.index("B")
        try package.rewriteIndex { $0.target = nil }
        let rows = try surveyed("B", of: package)
        #expect(functions(rows) == ["canonical(_:)"])
        #expect(rows.allSatisfy { $0.target == "B" && $0.firstSeenAt == Package.earlier })
    }

    @Test("a law read from a test names no target, and is tested with the target whose run reads it")
    func lawsOfTestsAreKept() throws {
        let package = try Package(["A": ["Names.swift": Self.source("normalized")]])
        try package.write("""
        import XCTest
        final class SquashTests: XCTestCase {
            func testSquashTwice() {
                let text = "A"
                let once = squash(text)
                let twice = squash(once)
                XCTAssertEqual(once, twice)
            }
        }

        """, to: "../Tests/ATests", "SquashTests.swift")
        let rows = try surveyed("A", of: package)
        #expect(rows.contains { $0.target == nil && $0.location.contains("SquashTests.swift") }, "\(rows)")
    }

    @Test("a folder of several targets is surveyed by its name")
    func aFolderOfTargetsIsSurveyed() throws {
        let package = try Package([
            "Kits/One": ["Names.swift": Self.source("normalized")], "C": ["Names.swift": Self.source("canonical")],
        ])
        try package.writeManifest(#".target(name: "One", path: "Sources/Kits/One"), .target(name: "C")"#)
        try package.index("C")
        #expect(functions(try surveyed("Kits", of: package)) == ["normalized(_:)"])
    }

    @Test("a target inside another one's folder isn't tested with it")
    func aNestedTargetIsLeftOut() throws {
        let package = try Package([
            "Outer": ["Names.swift": Self.source("normalized")],
            "Outer/Inner": ["Names.swift": Self.source("canonical")],
        ])
        try package.writeManifest(
            #".target(name: "Outer", exclude: ["Inner"]), .target(name: "Inner", path: "Sources/Outer/Inner")"#
        )
        #expect(functions(try surveyed("Outer", of: package)) == ["normalized(_:)"])
        #expect(functions(try surveyed("Inner", of: package)) == ["canonical(_:)"])
    }

    @Test("a target that isn't there is an error that lists those that are")
    func aMissingTargetIsAnError() throws {
        let package = try Package(["A": ["Names.swift": Self.source("normalized")]])
        let error = try #require(throws: ValidationError.self) {
            try SwiftInferCommand.ProveThenShow.scanDirectory(target: "AA", packageRoot: package.root)
        }
        #expect(error.message.hasSuffix("Available target(s): A."))
        let found = try SwiftInferCommand.ProveThenShow.scanDirectory(target: "A", packageRoot: package.root)
        #expect(found.path.hasSuffix("Sources/A"))
    }

    @Test("the manifest's folder for a target comes before another one of the target's name")
    func theManifestComesFirst() throws {
        let package = try Package(["A": ["Names.swift": Self.source("normalized")]])
        try package.write(Self.source("canonical"), to: "../Modules/A", "Names.swift")
        try package.writeManifest(#".target(name: "A", path: "Modules/A"), .target(name: "B", path: "Sources/A")"#)
        let found = try SwiftInferCommand.ProveThenShow.scanDirectory(target: "A", packageRoot: package.root)
        #expect(found.path.hasSuffix("Modules/A"))
    }
}
