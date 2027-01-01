import Foundation
@testable import SwiftInferCLI
import Testing

/// #749 — the checker's run had a limit and its `swift build` had none, so a build that hung stopped
/// the whole survey with no verdict, no error and no output.
///
/// The builds here are a stand-in `swift` found first on `PATH`, because everything under test is
/// what happens to real processes.
@Suite("Verifier subprocess — a hung build becomes an error, and nothing it started survives")
struct VerifierBuildTimeoutTests {

    /// A workdir holding a `swift` that runs `script`, and the environment that finds it.
    private struct FakeSwift {
        let root: URL
        let environment: [String: String]

        init(_ script: String) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("FakeSwift-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let swift = root.appendingPathComponent("swift")
            try "#!/bin/bash\n\(script)\n".write(to: swift, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swift.path)
            environment = ["PATH": "\(root.path):/usr/bin:/bin"]
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func timeoutReason(after timeout: TimeInterval) -> String? {
            do {
                _ = try VerifierSubprocess.runSwiftBuild(workdir: root, timeout: timeout, environment: environment)
            } catch let VerifyError.runnerCrashed(reason) {
                return reason
            } catch {
                Issue.record("unexpected error: \(error)")
            }
            return nil
        }

        func pid(_ name: String) throws -> pid_t {
            let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            return try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    /// Long enough for the stand-in to start on a machine under heavy load, where that has taken 3s.
    private static let limit: TimeInterval = 10
    /// A process that outlives the build holds its output open, and the drain then takes 30s more.
    private static let longest: TimeInterval = 35

    /// Records and kills what is still running. SIGKILL takes effect some time after it is sent.
    private static func expectGone(_ pids: [pid_t]) {
        for pid in pids {
            for _ in 0 ..< 100 where ProcessTree.isRunning(pid) { usleep(50_000) }
            guard ProcessTree.isRunning(pid) else { continue }
            Issue.record("process \(pid) outlived the build")
            kill(pid, SIGKILL)
        }
    }

    @Test("a build past its limit says so, and shows how far it got")
    func hungBuildTimesOut() throws {
        let fake = try FakeSwift("echo '[7/9] Compiling Subject'; exec sleep 60")
        defer { fake.remove() }
        let started = Date()
        let reason = try #require(fake.timeoutReason(after: Self.limit))
        #expect(Date().timeIntervalSince(started) < Self.longest)
        #expect(reason.hasPrefix("timed-out:"), "the survey reads this prefix: \(reason)")
        #expect(reason.contains("swift build"))
        #expect(reason.contains("[7/9] Compiling Subject"))
        #expect(!reason.contains("generator"), "no law ran, so no generator is to blame: \(reason)")
    }

    /// A verifier's output is cut when it floods. A build's isn't, because its end is what is shown.
    @Test("a long build log is reported by its last line")
    func longLogShowsItsEnd() throws {
        let fake = try FakeSwift("yes '[1/9]' | head -c 200000; echo '[7/9] Compiling Subject'; exec sleep 60")
        defer { fake.remove() }
        #expect(try #require(fake.timeoutReason(after: Self.limit)).contains("[7/9] Compiling Subject"))
    }

    /// SwiftPM starts each compiler in a process group of its own (`set -m` does that here), so
    /// neither the build's exit nor a signal to its group reaches them.
    @Test("the compilers a hung build started are killed with it", arguments: ["", "trap '' TERM"])
    func childrenAreKilled(trap: String) throws {
        let fake = try FakeSwift("""
        set -m
        cd "$(dirname "$0")"
        \(trap)
        bash -c 'echo $$ > child; sleep 300 & echo $! > grandchild; wait' &
        wait
        sleep 300
        """)
        defer { fake.remove() }
        let started = Date()
        #expect(fake.timeoutReason(after: Self.limit) != nil)
        #expect(Date().timeIntervalSince(started) < Self.longest, "a surviving child holds the pipe open")
        Self.expectGone([try fake.pid("child"), try fake.pid("grandchild")])
    }

    /// A slow build, unlike a stuck one, is still starting compilers when its time is up.
    @Test("a process that keeps starting others leaves none behind")
    func busyParentLeavesNoneBehind() throws {
        let fake = try FakeSwift("""
        cd "$(dirname "$0")"
        for ((n = 0; n < 2000; n++)); do sleep 300 & echo $! >> children; /bin/sleep 0.01; done
        """)
        defer { fake.remove() }
        let build = Process()
        build.executableURL = fake.root.appendingPathComponent("swift")
        try build.run()
        let list = fake.root.appendingPathComponent("children")
        func children() -> [pid_t] {
            let text = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
            return text.split(separator: "\n").compactMap { pid_t($0) }
        }
        for _ in 0 ..< 600 where children().count < 20 { usleep(50_000) }
        ProcessTree.kill(root: build.processIdentifier)
        #expect(children().count >= 20, "the stand-in must have been busy")
        Self.expectGone([build.processIdentifier] + children())
    }

    /// Fetching a dependency is reported on stderr, before anything reaches stdout.
    @Test("a build that hangs before it compiles shows what it was fetching")
    func hungFetchIsShown() throws {
        let fake = try FakeSwift("echo 'Fetching https://example.com/kit' >&2; exec sleep 60")
        defer { fake.remove() }
        let reason = try #require(fake.timeoutReason(after: Self.limit))
        #expect(reason.contains("Fetching https://example.com/kit"))
    }

    /// The survey's part: an error it can act on, not "out of scope, nothing to fix".
    @Test("the survey records a hung build as an error, and other failures as before")
    func surveyRecordsTheTimeout() {
        let context = SwiftInferCommand.Verify.RecordContext(
            identityHash: "0xA", templateName: "idempotence", primaryFunctionName: "f", carrier: "Int",
            tier: nil, subjectFingerprint: nil, lawDataFingerprint: nil, target: nil
        )
        let reason = "timed-out: `swift build` ran longer than 1800s"
        let hung = SwiftInferCommand.Verify.errorRecord(for: .runnerCrashed(reason: reason), context: context)
        #expect(hung.outcome == .measuredError)
        #expect(hung.outcomeDetail == reason)
        let missing = SwiftInferCommand.Verify.errorRecord(for: .runnerCrashed(reason: "no binary"), context: context)
        #expect(missing.outcome == .architecturalCoveragePending)
    }

    @Test("a build that finishes keeps its exit code and output")
    func finishedBuildIsUnaffected() throws {
        let fake = try FakeSwift("echo \"$@\"; exit 3")
        defer { fake.remove() }
        let output = try VerifierSubprocess.runSwiftBuild(
            workdir: fake.root, product: "Law", timeout: 30, environment: fake.environment
        )
        #expect(output.exitCode == 3)
        #expect(output.stdout.hasPrefix("build --package-path"))
        #expect(output.stdout.contains("--product Law"))
        #expect(output.stdout.contains("--no-color-diagnostics"), "Swift 6.4 colours what it prints to a pipe (#878)")
    }

    /// A cold build compiles swift-syntax, which takes minutes, so the run's limit is too short for it.
    @Test("the build's limit is well above the run's")
    func buildLimitIsGenerous() {
        #expect(VerifierSubprocess.defaultBuildTimeout >= 4 * VerifierSubprocess.defaultRunTimeout)
    }
}
