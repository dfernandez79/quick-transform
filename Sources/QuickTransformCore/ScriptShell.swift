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
    /// started. So does the end of the shell: nothing stays in the background.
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
    /// When the shell ended.
    private let ended = Locked<ContinuousClock.Instant?>(nil)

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

    /// Waits until a pipe can be used. False when the shell ended a while ago and the
    /// pipe is still open: a process that broke away has it, and could keep it forever.
    private func ready(_ file: Int32, _ event: Int32) -> Bool {
        while true {
            var request = pollfd(fd: file, events: Int16(event), revents: 0)
            if poll(&request, 1, 200) > 0 { return true }
            if let end = ended.withLock({ $0 }), ContinuousClock.now - end > .seconds(1) { return false }
        }
    }

    /// The exit status, or 128 plus the signal, as shells report it.
    func wait() -> Int32 {
        // Without collecting it yet: until then its pid can't be used again.
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) < 0, errno == EINTR {}
        ended.withLock { ended in
            ended = .now
            kill(-pid, SIGKILL) // what it left in the background, which would keep the pipes open
            _ = Self.running.withLock { $0.removeValue(forKey: pid) }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        }
        return info.si_code == CLD_EXITED ? info.si_status : 128 + info.si_status
    }

    /// Asks first, so a tool can end its own helpers (Mermaid starts a browser), and
    /// a moment later ends what is left.
    func stop(now: Bool = false) {
        ended.withLock { ended in
            guard ended == nil else { return }
            let tree = Self.tree(pid)
            if now {
                tree.forEach { $0.send(SIGKILL) }
                kill(-pid, SIGKILL)
                return
            }
            tree.forEach { $0.send(SIGTERM) }
            kill(-pid, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                tree.forEach { $0.send(SIGKILL) }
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
