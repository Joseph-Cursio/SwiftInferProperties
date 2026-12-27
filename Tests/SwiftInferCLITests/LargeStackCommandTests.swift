import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// Commands read deeply nested source without overflowing the stack (#748).
///
/// ⚠ **When the first test fails it kills the test process with `SIGBUS`**, so it shows as a crash
/// and not as a failed expectation.
@Suite("Commands on large stacks")
struct LargeStackCommandTests {

    /// The issue's example nests calls, which can't fail here: swift-syntax stops parsing those at
    /// 20 levels in a debug build. It doesn't limit an `else if` chain. 400 arms fit on a small
    /// stack in a debug build, and 1,000 don't.
    private static let deepSource = """
    func pick(_ n: Int) -> Int {
        \((0..<1_000).map { "if n == \($0) { return \($0) }" }.joined(separator: " else "))
        return -1
    }
    """

    /// `discover` crashed in TestLifter's parse. `discover-reducers` doesn't run TestLifter, and
    /// crashed in its own.
    @Test("a deeply nested file is scanned", arguments: ["discover", "discover-reducers"])
    func deepSourceIsScanned(command: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Deep.swift")
        try Self.deepSource.write(to: file, atomically: true, encoding: .utf8)

        await SwiftInferCommand.mainOnLargeStacks([command, "--sources", directory.path])
    }

    /// The test above calls `mainOnLargeStacks` itself, so it passes whatever the program calls.
    @Test("the program starts its commands on large stacks")
    func entryPointUsesLargeStacks() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let entry = root.appendingPathComponent("Sources/swift-infer/SwiftInferEntry.swift")
        let source = try String(contentsOf: entry, encoding: .utf8)
        #expect(source.contains("await SwiftInferCommand.mainOnLargeStacks()"))
    }

    @Test("a task and its child tasks all run on large stacks")
    func childTasksInheritTheStack() async {
        let sizes = await withTaskExecutorPreference(LargeStackExecutor.shared) {
            await withTaskGroup(of: Int.self) { group in
                for _ in 0..<50 { group.addTask { Self.stackSize() } }
                return await group.reduce(into: [Self.stackSize()]) { $0.append($1) }
            }
        }
        #expect(sizes.count == 51)
        #expect(sizes.allSatisfy { $0 >= LargeStackWorkers.stackSize })
    }

    /// `Thread.current` isn't available in an `async` function.
    private static func stackSize() -> Int { Thread.current.stackSize }
}
