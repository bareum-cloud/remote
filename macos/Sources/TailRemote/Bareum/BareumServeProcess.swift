import Darwin
import Foundation

enum BareumServeProcess {
    static func read(_ executable: String, arguments: [String], timeout: Duration = .seconds(3)) -> Data? {
        var pipeFD = [Int32](repeating: -1, count: 2)
        guard pipe(&pipeFD) == 0 else { return nil }
        let (reader, writer) = (pipeFD[0], pipeFD[1])
        defer { close(reader) }
        guard fcntl(reader, F_SETFL, O_NONBLOCK) != -1 else { close(writer); return nil }
        let pid = spawn(executable, arguments: arguments, reader: reader, writer: writer)
        close(writer)
        guard let pid else { return nil }

        let deadline = ContinuousClock.now + timeout
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var reachedEOF = false

        while ContinuousClock.now < deadline {
            let count = reachedEOF ? 0 : Darwin.read(reader, &buffer, buffer.count)
            if count > 0 {
                // 비정상 응답이 메모리를 계속 쓰는 것을 막는다.
                guard output.count + count <= 8 * 1024 * 1024 else { break }
                output.append(contentsOf: buffer.prefix(count))
                continue
            }
            if count < 0 && errno != EAGAIN && errno != EINTR { break }
            if count == 0 {
                reachedEOF = true
                var status: Int32 = 0
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid { return status == 0 ? output : nil }
                if result == -1 && errno != EINTR { return nil }
            }
            // 자식이 출력 파일을 잡고 있어도 읽기와 종료 대기는 같은 한도를 쓴다.
            var input = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
            if reachedEOF {
                usleep(10_000)
            } else {
                _ = poll(&input, 1, 10)
            }
        }
        kill(-pid, SIGKILL)
        while waitpid(pid, nil, 0) == -1 && errno == EINTR {}
        return nil
    }

    private static func spawn(_ executable: String, arguments: [String], reader: Int32, writer: Int32) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, writer, STDOUT_FILENO) == 0,
              (reader == STDOUT_FILENO || posix_spawn_file_actions_addclose(&actions, reader) == 0),
              (writer == STDOUT_FILENO || posix_spawn_file_actions_addclose(&actions, writer) == 0),
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0 else { return nil }

        var argv = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { for item in argv { free(item) } }
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "dumb"
        var env = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for item in env { free(item) } }
        guard argv.dropLast().allSatisfy({ $0 != nil }), env.dropLast().allSatisfy({ $0 != nil }) else { return nil }
        var pid: pid_t = 0
        return posix_spawn(&pid, executable, &actions, &attributes, &argv, &env) == 0 ? pid : nil
    }
}
