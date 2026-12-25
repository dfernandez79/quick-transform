import Darwin
import Foundation

/// `tools.shell`: a command in the user's login shell (design §7.3).
public enum ScriptShell {
    public struct Output: Sendable, Equatable {
        public var status: Int32
        public var stdout: Data
        public var stderr: Data
    }

    /// More than any clipboard needs, and less than would hurt the Mac.
    static let outputLimit = 64 << 20

    /// Runs the command and waits for it. Cancelling the task ends every process it
    /// started. The end of the shell ends what it left in the background, except a
    /// process that started a session of its own, as daemons do.
    public static func run(_ command: String, stdin: Data = Data(), shell: String = userShell,
                           directory: String = NSHomeDirectory()) async throws -> Output {
        try Task.checkCancellation()
        let child = try Child(shell: shell, command: command, directory: directory)
        return try await withTaskCancellationHandler {
            async let input: Void = onThread { child.write(stdin) }
            async let out = onThread { child.read(child.stdout) }
            async let err = onThread { child.read(child.stderr) }
            let status = await onThread { child.wait() }
            let (stdout, stderr, _) = await (out, err, input)
            try Task.checkCancellation()
            guard let stdout, let stderr else { throw ScriptError("The shell command printed more than \(outputLimit >> 20) MB.") }
            return Output(status: status, stdout: stdout, stderr: stderr)
        } onCancel: {
            child.stop()
        }
    }

    /// Ends the processes of every command that is running, for when the app quits.
    public static func stopAll() {
        for child in Child.running.withLock({ Array($0.values) }) { child.stop(now: true) }
    }

    public static var userShell: String {
        if let shell = ProcessInfo.processInfo.environment["SHELL"], shell.hasPrefix("/") { return shell }
        return getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_shell) } ?? "/bin/zsh"
    }

    /// Reads, writes and waits block, so they stay off the threads Swift tasks share.
    private static func onThread<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread { continuation.resume(returning: work()) }
        }
    }
}

/// A shell in a session of its own. Foundation's `Process` can't do that, and
/// without it there is no way to end what the shell started.
private final class Child: Sendable {
    static let running = Locked<[pid_t: Child]>([:])

    let pid: pid_t
    let stdin: Int32, stdout: Int32, stderr: Int32
    private struct State {
        /// When the shell and what it left were ended.
        var ended: ContinuousClock.Instant?
        /// When what is left after a request to stop is ended.
        var deadline: ContinuousClock.Instant?
    }
    private let state = Locked(State())

    init(shell: String, command: String, directory: String) throws {
        var fds = [Int32](repeating: -1, count: 6) // read and write ends of stdin, stdout, stderr
        for i in 0..<3 {
            guard fds.withUnsafeMutableBufferPointer({ pipe($0.baseAddress! + i * 2) }) == 0 else {
                fds.filter { $0 >= 0 }.forEach { close($0) }
                throw ScriptError("The shell didn't start: \(String(cString: strerror(errno)))")
            }
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, fds[0], 0)
        posix_spawn_file_actions_adddup2(&actions, fds[3], 1)
        posix_spawn_file_actions_adddup2(&actions, fds[5], 2)
        posix_spawn_file_actions_addchdir(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        // Only the three pipes are passed on. Any other open file stays here.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        var arguments = [shell, "-l", "-c", command].map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        var pid: pid_t = 0
        let error = posix_spawn(&pid, shell, &actions, &attributes, &arguments, environ)
        for i in [0, 3, 5] { close(fds[i]) }
        guard error == 0 else {
            for i in [1, 2, 4] { close(fds[i]) }
            throw ScriptError("The shell didn't start: \(String(cString: strerror(error)))")
        }
        self.pid = pid
        (stdin, stdout, stderr) = (fds[1], fds[2], fds[4])
        // A command that doesn't read its input must not end the app.
        _ = fcntl(stdin, F_SETNOSIGPIPE, 1)
        _ = fcntl(stdin, F_SETFL, O_NONBLOCK)
        Self.running.withLock { $0[pid] = self }
    }

    func write(_ data: Data) {
        defer { close(stdin) }
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count, ready(stdin, POLLOUT) {
                let count = Darwin.write(stdin, bytes.baseAddress! + done, bytes.count - done)
                if count < 0, errno == EINTR || errno == EAGAIN { continue }
                guard count > 0 else { return }
                done += count
            }
        }
    }

    /// Everything until the end. Nil when it is too much, and then the command ends.
    func read(_ file: Int32) -> Data? {
        defer { close(file) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while ready(file, POLLIN) {
            let count = Darwin.read(file, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[..<count])
            if data.count > ScriptShell.outputLimit {
                stop(now: true)
                return nil
            }
        }
        return data
    }

    /// Waits until a pipe can be used. False when the shell ended a while ago, or was
    /// stopped, and the pipe is still open: a process that broke away has it, and could
    /// keep it, and keep printing, forever.
    private func ready(_ file: Int32, _ event: Int32) -> Bool {
        while true {
            let state = state.withLock { $0 }
            if let end = state.ended, state.deadline != nil || ContinuousClock.now - end > .seconds(1) { return false }
            var request = pollfd(fd: file, events: Int16(event), revents: 0)
            if poll(&request, 1, 200) > 0 { return true }
        }
    }

    /// The exit status, or 128 plus the signal, as shells report it.
    func wait() -> Int32 {
        // Without collecting it yet: until then its pid, which is also the number of its
        // group and session, can't be used again.
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) < 0, errno == EINTR {}
        while !endRest() { usleep(20_000) }
        return info.si_code == CLD_EXITED ? info.si_status : 128 + info.si_status
    }

    /// Ends what the shell left in the background, which would keep the pipes open, and
    /// collects the shell. False while processes that were asked to stop still have time.
    private func endRest() -> Bool {
        state.withLock { state in
            if let deadline = state.deadline, ContinuousClock.now < deadline, !session().isEmpty { return false }
            kill(-pid, SIGKILL)
            // Twice, for one that started while the first list was made.
            for _ in 0..<2 { session().forEach { $0.send(SIGKILL) } }
            state.ended = .now
            _ = Self.running.withLock { $0.removeValue(forKey: pid) }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0, errno == EINTR {}
            return true
        }
    }

    /// Asks first, so a tool can end its own helpers (Mermaid starts a browser), and
    /// a moment later ends what is left.
    func stop(now: Bool = false) {
        state.withLock { state in
            let grace: Duration = now ? .zero : .milliseconds(500)
            state.deadline = min(state.deadline ?? .now + grace, .now + grace)
            guard state.ended == nil else { return }
            // Those the shell started, and those whose parent already ended.
            let members = Self.tree(pid) + session()
            if now {
                members.forEach { $0.send(SIGKILL) }
                kill(-pid, SIGKILL)
                return
            }
            Dictionary(members.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }).values.forEach { $0.send(SIGTERM) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                members.forEach { $0.send(SIGKILL) }
                self.stop(now: true)
            }
        }
    }

    /// A process, told apart from a later one with the same number by when it started.
    private struct Member {
        var pid: pid_t
        var started: UInt64

        init?(_ pid: pid_t) {
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
            self.pid = pid
            started = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
        }

        func send(_ signal: Int32) {
            if Member(pid)?.started == started { kill(pid, signal) }
        }
    }

    /// The processes in the shell's session, also those in another group or whose
    /// parent ended. Call it only until the shell is collected.
    private func session() -> [Member] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 100)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(0, count))).compactMap { candidate in
            // Known by its start before the check, so a later one isn't taken for it.
            guard getsid(candidate) == pid, let member = Member(candidate), getsid(candidate) == pid else { return nil }
            return member
        }
    }

    /// The process and all it started, including those in another process group.
    private static func tree(_ root: pid_t) -> [Member] {
        var found: [Member] = []
        var queue = [root]
        while let pid = queue.popLast(), found.count < 10_000 {
            if let member = Member(pid) { found.append(member) }
            var children = [pid_t](repeating: 0, count: 1024)
            let count = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.size))
            queue += children.prefix(Int(max(0, count)))
        }
        return found
    }
}

/// A value behind a lock.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withLock<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        try lock.withLock { try body(&value) }
    }
}
