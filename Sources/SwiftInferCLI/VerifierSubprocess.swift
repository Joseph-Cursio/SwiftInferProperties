import Foundation

/// V1.42.C.3 — wraps `Process` invocations of `swift build` and the
/// verifier binary that V1.42.C.2 / `VerifierWorkdir` synthesize.
///
/// Two distinct calls:
///   1. `swift build --package-path <workdir>` — produces the binary
///      at `<workdir>/.build/debug/SwiftInferVerifier`. Build failures
///      surface via the captured stderr.
///   2. The compiled binary itself — runs the property-check loop,
///      prints `VERIFY_*` markers V1.42.C.4 will parse, exits 0/1.
///
/// **Why two calls.** A single `swift run` would intermix build
/// chatter with the verifier's stdout, which breaks the `VERIFY_*`
/// parsing in C.4. Spawning the binary directly after `swift build`
/// keeps the verifier's stdout clean.
///
/// **`swift` resolution.** The harness uses `/usr/bin/env swift` so
/// the user's PATH-resolved Swift toolchain is what runs — usually
/// fine on macOS where the Xcode-managed toolchain symlinks `swift`
/// into `/usr/bin/`. Users with non-standard toolchain layouts can
/// set `SWIFT_PATH` env-var (V1.42.C.3.future hook; not yet wired).
public enum VerifierSubprocess {

    /// Raw subprocess result. V1.42.C.4 parses `stdout` for the
    /// `VERIFY_*` markers and renders the user-facing outcome.
    public struct Output: Equatable, Sendable {
        public let exitCode: Int32
        public let stdout: String
        public let stderr: String
        /// The time limit in seconds, when the run reached it and was killed; `nil` for a run that
        /// ended by itself.
        public let timedOutAfter: Int?

        public init(exitCode: Int32, stdout: String, stderr: String, timedOutAfter: Int? = nil) {
            self.exitCode = exitCode
            self.stdout = stdout
            self.stderr = stderr
            self.timedOutAfter = timedOutAfter
        }
    }

    /// Run `swift build` in the given workdir. Returns the
    /// captured output and exit code.
    ///
    /// V1.149 — `-Xswiftc -enable-testing` compiles every target (including
    /// the path-dependency user module) with testing enabled, so a stub's
    /// `@testable import <UserModule>` resolves `internal` symbols. Harmless
    /// for stdlib-carrier stubs that don't `@testable`-import anything.
    ///
    /// `--no-color-diagnostics` because Swift 6.4 colours its messages even into a pipe (#878), and the
    /// output is searched and shown as plain text. Every toolchain from 6.2, the oldest this package
    /// builds with, has the option.
    /// - Parameter product: when non-nil, builds **only** that product rather than
    ///   the whole package. Required by `SharedVerifierPackage`, where the package
    ///   holds one executable target per surveyed suggestion: a whole-package build
    ///   there returns **zero** binaries if any single stub fails to compile, which
    ///   would turn one bad emission into a blank run. Measured — 53 targets with one
    ///   deliberately broken stub: `swift build` produced nothing, `--product` built
    ///   52 and failed exactly the broken one.
    ///
    ///   `--target` is **not** an alternative: it exits 0 and emits only an
    ///   entitlement plist, so a caller keying on its exit code reports "built" for a
    ///   binary that does not exist.
    /// - Parameter environment: replaces the inherited one. For tests, which put a stand-in `swift`
    ///   first on `PATH`.
    public static func runSwiftBuild(
        workdir: URL,
        product: String? = nil,
        timeout: TimeInterval? = defaultBuildTimeout,
        environment: [String: String]? = nil
    ) throws -> Output {
        var arguments = [
            "swift", "build", "--package-path", workdir.path,
            "--no-color-diagnostics", "-Xswiftc", "-enable-testing",
        ]
        if let product {
            arguments.append(contentsOf: ["--product", product])
        }
        let result = try runProcess(
            executable: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: arguments,
            workingDirectory: workdir,
            environment: environment,
            timeout: timeout
        )
        guard let limit = result.timedOutAfter else { return result }
        // Fetching a dependency is reported on stderr, before anything reaches stdout.
        let output = result.stdout.isEmpty ? result.stderr : result.stdout
        throw VerifyError.runnerCrashed(
            reason: "timed-out: `swift build` ran longer than \(limit)s and was killed, so the law was never "
                + "checked." + (output.isEmpty ? "" : " Last output: \(output.suffix(400))")
        )
    }

    /// Wall-clock limit for one `swift build` (#749). Until then a build that hung stopped the survey
    /// for good, which `defaultRunTimeout` had already fixed for the checker's run.
    ///
    /// Well above the run's limit, because the first build in a workdir compiles the kit and
    /// swift-syntax. A slow build that is cut off loses little: SwiftPM keeps what it had compiled,
    /// so the next build in that workdir goes on from there.
    public static let defaultBuildTimeout: TimeInterval = 1_800

    /// Run the compiled `SwiftInferVerifier` binary at the
    /// canonical SwiftPM debug-build path. Caller is expected to
    /// have already invoked `runSwiftBuild` to produce the binary;
    /// if the path doesn't exist, this throws
    /// `VerifyError.runnerCrashed` with a load-bearing message.
    ///
    /// **V1.53.A** — injects `DYLD_LIBRARY_PATH` pointing at the
    /// active toolchain's swift-testing runtime directory. The
    /// verifier binary transitively links `libTesting.dylib` (via
    /// `swift-property-based`'s `import Testing`) but SwiftPM's
    /// linker bakes an rpath that doesn't match libTesting's actual
    /// install location on macOS. Cycle-49 (`docs/calibration-
    /// cycle-49-findings.md`) traced the 12 parse-error picks to
    /// `dyld: Library not loaded: @rpath/libTesting.dylib`; this
    /// env-var injection closes that gap at run-time without
    /// requiring workdir-synthesis changes.
    /// Wall-clock ceiling for a single verifier run.
    ///
    /// **A generated property can hang, and until now that wedged the survey.**
    /// The strategist's `.rawRepresentable` recipe for a `String`-raw enum emits
    /// `Gen<Character>.letterOrNumber.string(of: 0...8).compactMap { T(rawValue: $0) }`
    /// — random strings filtered for ones that happen to be a valid raw value.
    /// For any real enum the odds are effectively zero, so `compactMap` retries
    /// forever. Two such binaries spun at 100% CPU for over an hour during the
    /// self-dogfood road test while the survey reported nothing at all.
    ///
    /// This class of failure is nastier than the compile errors beside it. A
    /// stub that fails to build is loud and lands as `measured-error`; a stub
    /// that compiles, runs, and never terminates produces no verdict, no error,
    /// and no output — the survey simply stops. A bounded wait converts it into
    /// an honest `measured-error: timed-out`, or into the default pass's verdict
    /// when the run had printed that before it hung (`keepingVerdict`).
    ///
    /// 300s is deliberately generous: the slowest legitimate run measured in
    /// this repo (a full TCA corpus verify) is well under a minute, so anything
    /// past five minutes is a hang rather than a slow property.
    public static let defaultRunTimeout: TimeInterval = 300

    /// - Parameter product: the executable's name. Defaults to the single-workdir
    ///   target; `SharedVerifierPackage` passes the per-suggestion target so each law
    ///   still runs as **its own process** — a `predicate` law fails by trap, and the
    ///   trap must take one law rather than the batch.
    public static func runVerifierBinary(
        workdir: URL,
        product: String? = nil,
        extraEnvironment: [String: String] = [:],
        timeout: TimeInterval? = defaultRunTimeout
    ) throws -> Output {
        let binaryPath = workdir
            .appendingPathComponent(".build")
            .appendingPathComponent("debug")
            .appendingPathComponent(product ?? "SwiftInferVerifier")
        guard FileManager.default.fileExists(atPath: binaryPath.path) else {
            throw VerifyError.runnerCrashed(
                reason: "verifier binary not found at \(binaryPath.path); "
                    + "did `swift build` succeed in the workdir?"
            )
        }
        // V2.0 M8.D.2 — extraEnvironment merges over the testing-
        // library-path environment (caller's entries win). Used by
        // the shrinker (M8.D.3) to set SWIFT_INFER_PIN_SEQUENCE /
        // SWIFT_INFER_PIN_PREFIX_LENGTH per re-invocation.
        var env = environmentWithTestingRuntimePaths()
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        return try keepingVerdict(runProcess(
            executable: binaryPath,
            arguments: [],
            workingDirectory: workdir,
            environment: env,
            timeout: timeout,
            printsMarkers: true
        ))
    }

    /// `output`, unless the run was stopped at its limit before it had a verdict, which throws.
    ///
    /// The stub prints the default pass's verdict before it starts the companion laws and the edge
    /// pass, so a run stopped in those has answered the question it was started for.
    private static func keepingVerdict(_ output: Output) throws -> Output {
        guard let limit = output.timedOutAfter, !VerifyResultParser.hasVerdict(output) else { return output }
        throw VerifyError.runnerCrashed(reason: hungRunReason(limit: limit, stdout: output.stdout))
    }

    // MARK: - Process helper

    /// Thread-safe accumulator for a drained pipe.
    private final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()

        func append(_ data: Data) {
            lock.lock(); defer { lock.unlock() }
            storage.append(data)
        }

        var value: Data {
            lock.lock(); defer { lock.unlock() }
            return storage
        }
    }

    /// Test seam for `VerifierTimeoutTests`. The timeout's interesting behaviour
    /// is all real-process behaviour — SIGTERM escalation, pipe-buffer
    /// backpressure — so the tests drive actual subprocesses rather than a fake.
    static func runProcessForTesting(
        executable: URL,
        arguments: [String],
        workingDirectory: URL,
        timeout: TimeInterval?
    ) throws -> Output {
        try keepingVerdict(runProcess(
            executable: executable,
            arguments: arguments,
            workingDirectory: workingDirectory,
            timeout: timeout,
            printsMarkers: true
        ))
    }

    /// - Parameter printsMarkers: for a verifier, whose output is cut around its markers when it was
    ///   stopped (`withoutTheFlood`). A build's output is kept whole: its end is what is reported.
    private static func runProcess(
        executable: URL,
        arguments: [String],
        workingDirectory: URL,
        environment: [String: String]? = nil,
        timeout: TimeInterval? = nil,
        printsMarkers: Bool = false
    ) throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        if let environment {
            process.environment = environment
        }
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Drain both pipes on background queues rather than after
        // `waitUntilExit`. Reading only after the wait deadlocks whenever the
        // child outfills a 64 KB pipe buffer — the child blocks writing, we
        // block waiting — and that deadlock is indistinguishable from the hang
        // this timeout exists to catch. Draining concurrently also means a
        // timed-out run still returns whatever the child managed to print.
        let stdoutBox = DataBox()
        let stderrBox = DataBox()
        let drained = DispatchGroup()
        for (handle, box) in [
            (stdoutPipe.fileHandleForReading, stdoutBox),
            (stderrPipe.fileHandleForReading, stderrBox),
        ] {
            DispatchQueue.global(qos: .userInitiated).async(group: drained) {
                // As it arrives. A process that outlives this one can hold the pipe open, and then
                // the end of the file never comes and nothing of what was printed would be here.
                while case let data = handle.availableData, !data.isEmpty { box.append(data) }
            }
        }

        try process.run()
        let timedOut = waitForExit(process, timeout: timeout)
        // Bounded: both handles hit EOF once the child is gone.
        _ = drained.wait(timeout: .now() + 30)

        // Repaired, not refused: a killed run can stop inside a character, and one bad byte would
        // otherwise lose everything it had printed.
        // swiftlint:disable optional_data_string_conversion
        let cutsFlood = timedOut && printsMarkers
        let stdout = String(decoding: cutsFlood ? withoutTheFlood(stdoutBox.value) : stdoutBox.value, as: UTF8.self)
        let stderr = String(decoding: cutsFlood ? stderrBox.value.suffix(65_536) : stderrBox.value, as: UTF8.self)
        // swiftlint:enable optional_data_string_conversion
        guard timedOut else {
            return Output(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
        }
        // Not `terminationStatus`, which stops the program while the process hasn't been reaped.
        return Output(exitCode: SIGKILL, stdout: stdout, stderr: stderr, timedOutAfter: Int(timeout ?? 0))
    }

    /// What a stopped run printed, cut 64 KB after its last marker.
    ///
    /// A call that never returns may print all the while: gigabytes, which took minutes to split into
    /// lines. Nothing after the last marker is read but the end of that marker's own value.
    private static func withoutTheFlood(_ printed: Data) -> Data {
        let lastMarker = printed.range(of: Data("VERIFY_".utf8), options: .backwards)
        return printed.prefix(upTo: min((lastMarker?.lowerBound ?? 0) + 65_536, printed.endIndex))
    }

    private static func hungRunReason(limit: Int, stdout: String) -> String {
        "timed-out: the verifier ran longer than \(limit)s and was killed. The generated property did not "
            + "terminate — most often a filtering generator (`.compactMap { T(rawValue:) }` over random "
            + "strings) that can essentially never produce a value."
            + (stdout.isEmpty ? "" : " Partial stdout: \(stdout.prefix(400))")
    }

    /// Wait for `process`, returning `true` if the deadline passed first (in
    /// which case the process has been killed). A `nil` timeout waits forever,
    /// preserving the previous behaviour for callers that want it.
    ///
    /// **Event-driven, not a poll loop.** The first version of this read
    /// `Date()` in a `while` condition and slept 50ms per iteration. That is
    /// two defects at once, and SwiftProjectLint flagged both within hours —
    /// four `Non-Injected Nondeterminism` hits and two `Thread Sleep` hits, in
    /// code whose entire purpose is to make a *timing* behaviour testable
    /// (`docs/measurements/roadtest-self-dogfood.md` §14.4). `Process.terminationHandler`
    /// plus a semaphore waits on the actual event and takes its deadline from a
    /// monotonic source, so nothing reads the wall clock and nothing spins.
    private static func waitForExit(_ process: Process, timeout: TimeInterval?) -> Bool {
        guard let timeout else {
            process.waitUntilExit()
            return false
        }
        // `terminationHandler` fires once the child is reaped. Signalling a
        // semaphore from it turns "has it exited yet?" from a question we ask
        // repeatedly into one the OS answers once.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        // A child that exited between `run()` and the handler being installed
        // would never signal, so check once explicitly.
        if !process.isRunning { exited.signal() }

        if exited.wait(timeout: .now() + timeout) == .success {
            process.waitUntilExit()
            return false
        }
        // SIGKILL, because a hung generator loop ignores SIGTERM, and to everything it started.
        ProcessTree.kill(root: process.processIdentifier)
        // Limited too: on Linux, Foundation reports an exit only once every process that inherited
        // its socket is gone, and one whose parent had already exited could not be found above.
        _ = exited.wait(timeout: .now() + 2)
        return true
    }
}
