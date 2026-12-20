import Foundation

/// Run as a standalone executable. No Terminal, provider account or real history is used.
@main
enum RecoveryTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ReTerm-test-' \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        setenv("RETERM_HOME", root.path, 1)
        precondition(Paths.support.path == root.path)
        let folder = root.appendingPathComponent("a 'quoted' folder $HOME")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let shell = Entry(kind: "shell", cwd: folder.path, tty: "ttys001")
        let claude = Entry(kind: "claude", cwd: folder.path, tty: "ttys002", sessionId: "private-id")
        let codex = Entry(kind: "codex", cwd: folder.path, tty: "ttys003", sessionId: "sample-id")
        let picker = Entry(kind: "codex", cwd: folder.path, tty: "ttys004")
        let missing = Entry(kind: "shell", cwd: root.appendingPathComponent("gone").path, tty: "ttys005")
        precondition(Recovery.preflight(shell) { _ in fatalError() } == nil)
        precondition(Recovery.preflight(missing) == .missingFolder)
        precondition(Recovery.preflight(claude) { _ in false } == .missingCommand("claude"))
        precondition(Recovery.preflight(picker) { $0 == "codex" } == nil)
        for id in [nil, "", "--help", "bad/name", "a b"] as [String?] {
            var invalid = claude
            invalid.sessionId = id
            precondition(Recovery.preflight(invalid) { _ in fatalError() } == .invalidSession)
        }

        let conversation = "57ad8f81-f84e-4d42-bfa5-7afbbf2cc16c"
        let agy = Entry(kind: "agy", cwd: folder.path, tty: "ttys006", sessionId: conversation)
        let fresh = Entry(kind: "agy", cwd: folder.path, tty: "ttys007")
        precondition(Recovery.preflight(agy) { $0 == "agy" } == nil)
        precondition(Recovery.preflight(fresh) { _ in false } == .missingCommand("agy"))
        precondition(Recovery.preflight(fresh) { $0 == "agy" } == nil)
        precondition(storedTopic(for: agy) == nil)
        for id in ["sample-id", "", "--continue", conversation + "\n", conversation + ";echo unsafe"] {
            var invalid = agy
            invalid.sessionId = id
            precondition(Recovery.preflight(invalid) { _ in fatalError() } == .invalidSession)
        }
        for option in ["--conversation", "--resume", "-r"] {
            for flags in [[option, conversation], ["\(option)=\(conversation)"]] {
                let argv = ["/path with spaces/agy", "--project", "folder name"] + flags
                precondition(Antigravity.interactive(argv)?.conversation == conversation)
            }
        }
        for args in [[], ["--continue"], ["-c"], ["--resume", "not-a-uuid"],
                     ["-r", conversation, "-c"], ["--resume", conversation, "--conversation", conversation],
                     ["--model=flash", "--sandbox"], ["-i", "launch --conversation \(conversation)"]] {
            let parsed = Antigravity.interactive(["agy"] + args)
            precondition(parsed != nil && parsed?.conversation == nil)
        }
        for args in [["usage", "--json"], ["conversations", "list"], ["acp"], ["agent"],
                     ["-p", "value"], ["--print=value"], ["--prompt", "value"], ["--help"], ["--hub"],
                     ["--conversation", conversation, "--print", "value"], ["server", "run"],
                     ["--resume"], ["--unknown"], ["--model", "--print"], [""]] {
            precondition(Antigravity.interactive(["agy"] + args) == nil)
        }
        precondition(Antigravity.interactive(["not-agy", "-r", conversation]) == nil)
        // Synthetic KERN_PROCARGS2. Stop at argc, keeping prompt boundaries intact.
        let argv = ["agy", "-i", "test --resume \(conversation)"]
        let record = [UInt8](arrayLiteral: 3, 0, 0, 0) +
            Array(("/bin/agy\0\0\0" + argv.joined(separator: "\0") + "\0--resume\0" + conversation + "\0").utf8)
        precondition(Antigravity.arguments(record[...]) == argv)
        precondition(Antigravity.arguments(record.prefix(10)) == nil)

        let files = Recovery.Files()
        precondition(files.status != Recovery.Files().status)
        let tty = "/dev/ttys123\n"
        for text in ["", "/dev/console", "ttys123", "not a tty"] {
            precondition(Recovery.outcome(shell, status: text, expired: false) { _, _ in fatalError() } == nil)
            precondition(Recovery.outcome(shell, status: text, expired: true) { _, _ in fatalError() } == .unverified)
        }
        for entry in [shell, claude, codex] {
            precondition(Recovery.outcome(entry, status: tty, expired: false) { _, _ in false } == nil)
            precondition(Recovery.outcome(entry, status: tty, expired: true) { _, _ in false } == .unverified)
            precondition(Recovery.outcome(entry, status: tty, expired: false) { _, tab in tab == "ttys123" } == .confirmed)
        }
        precondition(Recovery.outcome(agy, status: tty, expired: false) { _, _ in true } == .agyRequested)
        precondition(Recovery.outcome(fresh, status: tty, expired: false) { _, _ in true } == .agyFresh)
        precondition(Recovery.outcome(agy, status: tty, expired: true) { _, _ in false } == .unverified)
        precondition(Recovery.outcome(picker, status: tty, expired: false) { _, _ in true } == .picker)
        precondition(Recovery.outcome(codex, status: "ended", expired: false) == .unverified)
        precondition(Recovery.outcome(codex, status: "failed", expired: false) == .commandFailed)
        precondition(Recovery.outcome(missing, status: "folder", expired: false) == .missingFolder)

        // Exercise the real script, replacing tty and the login shell with local fixtures.
        let stub = root.appendingPathComponent("login")
        try "#!/bin/sh\nif [ \"$1\" = -lic ]; then echo \"$2\" > \"$LOG\"; exit 9; fi\npwd > \"$DIR\"\n"
            .write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        let log = root.appendingPathComponent("log"), dir = root.appendingPathComponent("dir")
        for (entry, expected) in [(shell, tty), (claude, "failed\n"), (codex, "failed\n"), (agy, "failed\n"), (fresh, "failed\n"), (missing, "folder\n")] {
            let script = files.script(for: entry).replacingOccurrences(of: "/usr/bin/tty", with: "echo /dev/ttys123")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-fc", script]
            proc.environment = ["SHELL": stub.path, "LOG": log.path, "DIR": dir.path, "TERM": "dumb", "PATH": "/usr/bin:/bin"]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            proc.waitUntilExit()
            let signal = try String(contentsOf: files.status, encoding: .utf8)
            precondition(signal == expected)
            if entry.isSession {
                let command = try String(contentsOf: log, encoding: .utf8)
                switch entry.kind {
                case "agy":
                    precondition(command == (entry.sessionId == nil ? "agy\n" : "agy --conversation \(conversation)\n"))
                case "codex": precondition(command == "codex resume sample-id\n")
                default: precondition(command == "claude --resume private-id\n")
                }
            }
            if entry.id != missing.id {
                let observed = try String(contentsOf: dir, encoding: .utf8).trimmingCharacters(in: .newlines)
                precondition(URL(fileURLWithPath: observed).resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path)
            }
        }

        // Mark only an independently confirmed history entry. Skip pins, failures, and duplicate clicks.
        let entries = [shell, claude, codex, picker, agy, fresh]
        precondition(History.add(Snapshot(closed: true, entries: entries)))
        var done = false
        Recovery.open(entries + [shell], historyIDs: [shell.id, claude.id, picker.id, agy.id, fresh.id], launcher: { entry, complete in
            DispatchQueue.main.async {
                if entry.kind == "agy" { complete(entry.sessionId == nil ? .agyFresh : .agyRequested) }
                else { complete(entry.id == claude.id ? .commandFailed : entry.id == picker.id ? .picker : .confirmed) }
            }
        }) { report in
            precondition(Thread.isMainThread && report.confirmed == 2 && report.unverified == 3 && report.failed == 1)
            precondition(!report.message.contains(conversation))
            precondition(!report.message.contains("private-id") && !report.message.contains(root.path))
            precondition(History.load().first?.entries.map(\.reopened) == [true, false, false, false, false, false])
            done = true
        }
        Recovery.open([shell], launcher: { _, _ in fatalError() }) { precondition($0.confirmed == 0) }
        let deadline = Date().addingTimeInterval(5)
        while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        precondition(done)
        Lang.override = .english
        precondition(displayTitle("Confidential", cwd: folder.path, hidden: true) == "Private session")
        print("Recovery tests passed")
    }
}
