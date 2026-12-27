import Foundation

/// Runs a task, and the child tasks it starts, on threads with `LargeStackWorkers.stackSize`.
///
/// `swift-infer` runs every command on it (`SwiftInferCommand.mainOnLargeStacks(_:)`). A command
/// runs in an `async` context, and Swift's own threads for that have about 512 KB. Parsing deeply
/// nested source, or walking its tree, overflows that and kills the process with `SIGBUS`. Moving
/// the threads rather than each parse covers every scanner a command reaches.
///
/// The threads last as long as the process, so there is one shared pool.
package final class LargeStackExecutor: TaskExecutor, @unchecked Sendable {

    package static let shared = LargeStackExecutor()

    /// Guards `jobs`, and wakes a thread when one arrives.
    private let condition = NSCondition()
    private var jobs: [UnownedJob] = []

    private init() {
        for _ in 0..<max(1, ProcessInfo.processInfo.activeProcessorCount) {
            let thread = Thread { [self] in
                while true { next().runSynchronously(on: asUnownedTaskExecutor()) }
            }
            thread.stackSize = LargeStackWorkers.stackSize
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    package func enqueue(_ job: consuming ExecutorJob) {
        let unowned = UnownedJob(job)
        condition.withLock { jobs.append(unowned) }
        condition.signal()
    }

    /// The oldest job, waiting for one if there is none.
    private func next() -> UnownedJob {
        condition.withLock {
            while jobs.isEmpty { condition.wait() }
            return jobs.removeFirst()
        }
    }
}
