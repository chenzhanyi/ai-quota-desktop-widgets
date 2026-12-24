import Darwin
import Foundation

/// One owner for the process group, waitpid and both pipes. No timer can signal a reaped PID.
enum SubprocessRunner {
    struct Output {
        var stdout: String
        var stderr: String
        var status: Int32
        var timedOut: Bool
        var drained = false
    }

    private static func spawn(_ path: String, args: [String], cwd: String?, env: [String: String],
                              stdout: Int32, stderr: Int32?) throws -> pid_t {
        func check(_ result: Int32) throws {
            if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EINVAL) }
        }
        guard path.hasPrefix("/"), !path.utf8.contains(0), !args.contains(where: { $0.utf8.contains(0) }),
              cwd?.utf8.contains(0) != true else { throw POSIXError(.EINVAL) }
        var fileActions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        try check(posix_spawn_file_actions_init(&fileActions))
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        try check(posix_spawnattr_init(&attrs))
        defer { posix_spawnattr_destroy(&attrs) }
        // Establish a new group before exec, without changing the parent process or working directory.
        try check(posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
        try check(posix_spawnattr_setpgroup(&attrs, 0))
        try check(posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
        try check(posix_spawn_file_actions_adddup2(&fileActions, stdout, STDOUT_FILENO))
        if let stderr {
            try check(posix_spawn_file_actions_adddup2(&fileActions, stderr, STDERR_FILENO))
        } else {
            try check(posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0))
        }
        if let cwd {
            if #available(macOS 26, *) {
                try check(posix_spawn_file_actions_addchdir(&fileActions, cwd))
            } else {
                try check(posix_spawn_file_actions_addchdir_np(&fileActions, cwd))
            }
        }
        let argv = ([path] + args).map { strdup($0) } + [nil]
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        guard !argv.dropLast().contains(nil), !envp.dropLast().contains(nil) else { throw POSIXError(.ENOMEM) }
        var pid: pid_t = 0
        try check(posix_spawn(&pid, path, &fileActions, &attrs, argv, envp))
        return pid
    }

    static func run(
        executable: String,
        args: [String],
        cwd: String? = nil,
        environment: [String: String]? = nil,
        timeout: Double = 15,
        captureStderr: Bool = true,
        maxBytes: Int = 512 * 1024,
        captureTail: Bool = false
    ) -> Output {
        let deadline = DispatchTime.now() + max(0, timeout)
        let pipes = captureStderr ? [Pipe(), Pipe()] : [Pipe()]
        defer { for pipe in pipes { try? pipe.fileHandleForReading.close() } }
        var fds = pipes.map { pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        let pid: pid_t
        do {
            for fd in fds where fcntl(fd.fd, F_SETFL, O_NONBLOCK) == -1 { throw POSIXError(.EIO) }
            pid = try spawn(executable, args: args, cwd: cwd, env: environment ?? ProcessInfo.processInfo.environment,
                            stdout: pipes[0].fileHandleForWriting.fileDescriptor,
                            stderr: captureStderr ? pipes[1].fileHandleForWriting.fileDescriptor : nil)
        } catch {
            return Output(stdout: "", stderr: error.localizedDescription, status: -1, timedOut: false)
        }
        for pipe in pipes { try? pipe.fileHandleForWriting.close() }

        var status: Int32 = 0
        var exited: DispatchTime?
        var timedOut = false
        var complete = true
        var bytes = [UInt8](repeating: 0, count: 65536)
        var buffers = [Data(), Data()]
        let limit = max(0, maxBytes)
        while true {
            if exited == nil {
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid {
                    exited = .now()
                } else if result == -1 {
                    if errno == EINTR { continue }
                    return Output(stdout: "", stderr: "waitpid failed", status: -1, timedOut: false)
                } else if DispatchTime.now() >= deadline {
                    timedOut = true
                    // Keep the leader unreaped until escalation so its group ID cannot be reused.
                    kill(-pid, SIGTERM)
                    usleep(500_000)
                    kill(-pid, SIGKILL)
                    while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
                    break
                }
            }
            if let exited {
                if fds.allSatisfy({ $0.fd < 0 }) { break }
                if DispatchTime.now() >= min(deadline, exited + 0.25) { complete = false; break }
            }
            let count = poll(&fds, nfds_t(fds.count), 20)
            if count <= 0 { continue }
            for i in fds.indices where fds[i].revents != 0 {
                let n = read(fds[i].fd, &bytes, bytes.count)
                if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                if n <= 0 {
                    if n < 0 { complete = false }
                    fds[i].fd = -1
                    continue
                }
                if buffers[i].count + n > limit { complete = false }
                if captureTail {
                    buffers[i].append(contentsOf: bytes.prefix(n))
                    buffers[i] = buffers[i].suffix(limit)
                } else {
                    buffers[i].append(contentsOf: bytes.prefix(min(n, limit - buffers[i].count)))
                }
            }
        }
        // Darwin encodes the termination signal in the low seven bits and exit status in the next byte.
        let exitCode = (status & 0x7f) == 0 ? (status >> 8) & 0xff : -1
        func text(_ data: Data) -> String { String(data: data, encoding: .utf8) ?? "" }
        return Output(stdout: text(buffers[0]),
                      stderr: timedOut ? L("執行逾時", "执行超时", "Timed out") : text(buffers[1]),
                      status: timedOut ? -1 : exitCode, timedOut: timedOut, drained: complete && !timedOut)
    }
}
