import Foundation
import Darwin

/// Read-only quota queries. Run on a background queue, never on the UI thread.
enum UsageCLI {
    static func gemini() -> Data? {
        guard var cli = Command(["~/.gemini/bin/agy", "~/.local/bin/agy", "/opt/homebrew/bin/agy",
                                 "/usr/local/bin/agy"], ["usage", "--json"]) else { return nil }
        defer { cli.close() }
        do {
            while try cli.readChunk() {}
            guard cli.exited.wait(timeout: cli.deadline) == .success,
                  cli.process.terminationStatus == 0, !cli.buffer.isEmpty else { return nil }
            return cli.buffer
        } catch { return nil }
    }

    static func codex() -> Data? {
        let paths = ["~/.local/bin/codex",
                     "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                     "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                     "/Applications/Codex.app/Contents/Resources/codex",
                     "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        guard var cli = Command(paths, ["app-server", "--listen", "stdio://"], interactive: true) else { return nil }
        defer { cli.close() }
        do {
            try cli.send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"reterm","title":"ReTerm","version":"0.7.0"}}}"#)
            _ = try cli.reply(to: 1)
            try cli.send(#"{"method":"initialized"}"#)
            try cli.send(#"{"id":2,"method":"account/rateLimits/read"}"#)
            return try JSONSerialization.data(withJSONObject: cli.reply(to: 2))
        } catch { return nil }
    }

    private enum Failure: Error { case unavailable }

    private struct Command {
        let process = Process()
        let exited = DispatchSemaphore(value: 0)
        let deadline = DispatchTime.now() + .seconds(18)
        let input: Pipe?
        let output = Pipe()
        var buffer = Data()
        private var remaining = 1_048_576

        init?(_ paths: [String], _ arguments: [String], interactive: Bool = false) {
            guard let first = paths.first else { return nil }
            let name = (first as NSString).lastPathComponent
            let search = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
                .filter { $0.hasPrefix("/") }.map { String($0) + "/" + name }
            guard let path = (paths + search).map({ ($0 as NSString).expandingTildeInPath })
                .first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }
            input = interactive ? Pipe() : nil
            // A CLI exiting before a write must not deliver SIGPIPE to ReTerm.
            if let fd = input?.fileHandleForWriting.fileDescriptor {
                guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return nil }
            }
            process.executableURL = URL(fileURLWithPath: path)
            process.currentDirectoryURL = URL(fileURLWithPath: "/")
            process.arguments = arguments
            // Homebrew's npm launcher can need /usr/bin/env node even when
            // Launch Services gave the menu bar app only the system PATH.
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = (environment["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
            process.environment = environment
            process.standardInput = input ?? FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [exited] _ in exited.signal() }
            do { try process.run() } catch { return nil }
        }

        func send(_ line: String) throws {
            guard let handle = input?.fileHandleForWriting else { throw Failure.unavailable }
            try handle.write(contentsOf: Data((line + "\n").utf8))
        }

        // Codex uses newline-delimited JSON. A read may contain partial lines,
        // multiple messages, or notifications interleaved with the replies.
        mutating func reply(to id: Int) throws -> [String: Any] {
            while true {
                guard DispatchTime.now() < deadline else { throw Failure.unavailable }
                guard let end = buffer.firstIndex(of: 10) else {
                    guard try readChunk() else { throw Failure.unavailable }
                    continue
                }
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      message["method"] == nil, message["id"] as? Int == id else { continue }
                guard message["error"] == nil, let result = message["result"] as? [String: Any]
                else { throw Failure.unavailable }
                return result
            }
        }

        // One deadline and one byte budget cover all reads, including notifications.
        mutating func readChunk() throws -> Bool {
            let now = DispatchTime.now()
            guard now < deadline else { throw Failure.unavailable }
            let milliseconds = Int32((deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000)
            var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, milliseconds) > 0 else { throw Failure.unavailable }
            var bytes = [UInt8](repeating: 0, count: 16_384)
            let count = Darwin.read(descriptor.fd, &bytes, bytes.count)
            guard count >= 0, count <= remaining else { throw Failure.unavailable }
            remaining -= count
            buffer.append(contentsOf: bytes.prefix(count))
            return count > 0
        }

        func close() {
            // EOF normally stops app-server. Bound cleanup even if a helper wedges.
            try? input?.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            guard process.isRunning, exited.wait(timeout: .now() + .milliseconds(350)) == .timedOut else { return }
            let pid = process.processIdentifier
            guard process.isRunning, pid > 1 else { return }
            let target = getpgid(pid) == pid ? -pid : pid
            kill(target, SIGTERM)
            if exited.wait(timeout: .now() + .milliseconds(350)) == .timedOut, process.isRunning {
                kill(target, SIGKILL)
                _ = exited.wait(timeout: .now() + .milliseconds(350))
            }
        }
    }
}
