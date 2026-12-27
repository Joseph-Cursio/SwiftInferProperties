import Foundation

/// Kills a process and everything it started (#749).
///
/// Killing `swift build` alone leaves its compilers running, and so does killing its process group:
/// SwiftPM gives each compiler and linker a group of its own (measured on 6.4.1). They would go on
/// using the CPU, and hold the build's output pipe open. So this follows parent links.
///
/// **Only what the root still has a chain of living parents to is found.** A process whose parent has
/// exited belongs to `launchd` or `init`, and nothing then says who started it. That is why the root
/// is not asked to stop with SIGTERM first: it would exit, and take the links with it.
enum ProcessTree {

    /// The start time tells a process from a later one that was given the same number.
    private struct Member: Equatable {
        let pid: pid_t
        let started: UInt64

        init?(_ pid: pid_t) {
            guard let state = ProcessTree.state(of: pid) else { return nil }
            self.pid = pid
            started = state.started
        }

        var current: State? {
            guard let state = ProcessTree.state(of: pid), state.started == started else { return nil }
            return state
        }

        /// Returns once the process has stopped, because SIGSTOP takes effect some time after it is
        /// sent and the process can start another in between. Gives up after a second.
        func stop() {
            guard current != nil else { return }
            send(SIGSTOP, to: pid)
            for _ in 0 ..< 1_000 {
                guard let state = current, !state.isStopped else { return }
                usleep(1_000)
            }
        }
    }

    private struct State {
        let started: UInt64
        let isStopped: Bool
    }

    /// Stop every process before listing its children, until a pass finds no new one, then kill them.
    static func kill(root: pid_t) {
        var members = [Member(root)].compactMap(\.self)
        var index = 0
        var quietPasses = 0
        // Two quiet passes: a process still being started can be listed before it can be described.
        while quietPasses < 2 {
            while index < members.count {
                members[index].stop()
                index += 1
            }
            let found = members.filter { $0.current != nil }.flatMap { children(of: $0.pid) }.compactMap(Member.init)
            for member in found where !members.contains(member) { members.append(member) }
            quietPasses = index == members.count ? quietPasses + 1 : 0
            if quietPasses == 1 { usleep(2_000) }
        }
        for member in members where member.current != nil { send(SIGKILL, to: member.pid) }
    }

    /// Whether the process is running. One that has exited is not, even if nothing has reaped it yet.
    static func isRunning(_ pid: pid_t) -> Bool { state(of: pid) != nil }

    #if canImport(Darwin)

    private static func state(of pid: pid_t) -> State? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        guard info.pbi_status != UInt32(SZOMB) else { return nil }
        return State(
            started: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec,
            isStopped: info.pbi_status == UInt32(SSTOP)
        )
    }

    private static func children(of pid: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 4_096)
        let count = proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(max(0, Int(count))))
    }

    #else

    private static func state(of pid: pid_t) -> State? {
        // Fields 3 and 22 of proc_pid_stat(5). A zombie has exited, and only waits to be reaped.
        guard let fields = statFields(of: pid), fields.count > 19, fields[0] != "Z",
              let started = UInt64(fields[19]) else { return nil }
        return State(started: started, isStopped: fields[0] == "T")
    }

    private static func children(of pid: pid_t) -> [pid_t] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
        return entries.compactMap { pid_t($0) }.filter { candidate in
            guard let fields = statFields(of: candidate), fields.count > 1 else { return false }
            return fields[1] == String(pid)
        }
    }

    /// `/proc/<pid>/stat` from its third field on (state, parent, …). The second is the command's
    /// name in parentheses, which can itself hold spaces and parentheses.
    private static func statFields(of pid: pid_t) -> [Substring]? {
        guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8),
              let nameEnd = stat.lastIndex(of: ")") else { return nil }
        return stat[stat.index(after: nameEnd)...].split(whereSeparator: \.isWhitespace)
    }

    #endif
}

/// `kill(2)`, which `ProcessTree.kill(root:)` would otherwise hide.
private func send(_ signal: Int32, to pid: pid_t) {
    _ = kill(pid, signal)
}
