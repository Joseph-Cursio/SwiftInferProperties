import Foundation
@testable import SwiftInferCore
import SwiftParser
import SwiftSyntax
import Testing

/// A hand-written loop that climbs directories ends for the paths one thinks of, and never for `"."` in a deleted
/// folder.
@Suite("Only `DirectoryAncestors` climbs directories in a loop")
struct OnlyOneDirectoryWalkTests {

    /// The `while` and `repeat` loops that go to a parent directory.
    private final class Loops: SyntaxVisitor {
        private var depth = 0
        var count = 0

        override func visit(_: WhileStmtSyntax) -> SyntaxVisitorContinueKind { enter() }
        override func visitPost(_: WhileStmtSyntax) { depth -= 1 }
        override func visit(_: RepeatStmtSyntax) -> SyntaxVisitorContinueKind { enter() }
        override func visitPost(_: RepeatStmtSyntax) { depth -= 1 }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            let climbs = ["deletingLastPathComponent", "deleteLastPathComponent"].contains(node.baseName.text)
            if climbs, depth > 0 { count += 1 }
            return .visitChildren
        }

        private func enter() -> SyntaxVisitorContinueKind {
            depth += 1
            return .visitChildren
        }
    }

    private static func loops(in source: String) -> Int {
        let loops = Loops(viewMode: .sourceAccurate)
        loops.walk(Parser.parse(source: source))
        return loops.count
    }

    @Test("no other file of the sources has such a loop")
    func sources() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = SwiftSourceFiles.sorted(in: root.appendingPathComponent("Sources"))
        #expect(files.count > 100)
        let climbing = try files.filter { file in
            let source = try String(contentsOf: file, encoding: .utf8)
            return source.contains("LastPathComponent") && Self.loops(in: source) > 0
        }
        #expect(
            climbing.map(\.lastPathComponent) == ["DirectoryAncestors.swift"],
            "use DirectoryAncestors, or name the parent folder outside the loop if nothing climbs there"
        )
    }

    @Test("each way to write the loop is found", arguments: [
        ("while true { let up = url.deletingLastPathComponent(); if up == url { break }; url = up }", 1),
        ("while url.path != \"/\" { url.deleteLastPathComponent() }", 1),
        ("repeat { url = url.deletingLastPathComponent() } while url.path != \"/\"", 1),
        ("while path != \"/\" { path = (path as NSString).deletingLastPathComponent }", 1),
        ("let up = url.deletingLastPathComponent(); while true { break }", 0),
    ])
    func found(source: String, count: Int) {
        #expect(Self.loops(in: source) == count)
    }

    /// `/a/..` has the parent `/a/../..`, so a loop up to `/` never ended. Should it come back, this test hangs.
    @Test("a file whose path has `..` in it gets the conditions of its own package")
    func dotsInAPath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("App/Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try "struct A {}".write(to: sources.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
        let file = root.path + "/App/../App/Sources/A.swift"
        #expect(InactiveClauses.conditions(forFile: file) == nil)
        try "let package = Package(name: \"App\")".write(
            to: root.appendingPathComponent("App/Package.swift"), atomically: true, encoding: .utf8
        )
        #expect(InactiveClauses.conditions(forFile: file) != nil)
    }
}
