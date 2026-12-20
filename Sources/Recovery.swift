import AppKit

/// Terminal accepting a .command is only the start of a restore. Each attempt gets
/// its own files, and only a matching process on its new tty can confirm success.
enum Recovery {
    enum Outcome: Equatable {
        case confirmed, unverified, picker, agyFresh, agyRequested, missingFolder, missingCommand(String), invalidSession, launchFailed, commandFailed

        var issue: String? {
            switch self {
            case .confirmed: return nil
            case .unverified:
                return L("Check Terminal before retrying. ReTerm could not verify the folder or session.",
                         "未能确认目录或会话是否恢复，请先查看 Terminal 再重试。")
            case .picker:
                return L("Choose a session in the Codex picker. No session ID was saved.",
                         "未保存会话编号，请在 Codex 中选择要恢复的会话。")
            case .agyFresh:
                return L("Antigravity started in the saved folder. No conversation ID was saved, so this is a fresh start.",
                         "Antigravity 已在原目录启动。未保存会话编号，因此打开了新会话。")
            case .agyRequested:
                return L("Antigravity started with the saved conversation ID. Check the conversation in Terminal.",
                         "已用保存的会话编号启动 Antigravity。请在 Terminal 中核实实际打开的对话。")
            case .missingFolder:
                return L("The original folder is unavailable. Check the drive and permissions.",
                         "无法访问原文件夹，请检查磁盘连接和权限。")
            case .missingCommand(let command):
                return L("Could not find \(command) in your login shell. Check its installation and PATH.",
                         "登录 shell 中找不到 \(command)，请检查安装和 PATH。")
            case .invalidSession:
                return L("The saved session ID is missing or invalid.", "保存的会话编号缺失或无效。")
            case .launchFailed:
                return L("Could not start Terminal. Check permissions and try again.", "未能启动 Terminal，请检查权限后重试。")
            case .commandFailed:
                return L("The resume command failed. Check the error in Terminal.", "恢复命令执行失败，请查看 Terminal 中的错误信息。")
            }
        }
    }

    struct Report {
        fileprivate var results: [Outcome] = []
        var confirmed: Int { results.filter { $0 == .confirmed }.count }
        var unverified: Int { results.filter { [.unverified, .picker, .agyFresh, .agyRequested].contains($0) }.count }
        var failed: Int { results.count - confirmed - unverified }

        var message: String {
            var lines = [L("\(confirmed) confirmed · \(unverified) unverified · \(failed) failed",
                           "已确认 \(confirmed) 项 · 待核实 \(unverified) 项 · 失败 \(failed) 项")]
            for issue in results.compactMap(\.issue) where !lines.contains(issue) { lines.append(issue) }
            return lines.joined(separator: "\n\n")
        }

        func presentIssues() {
            guard unverified + failed > 0 else { return }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L("Review recovery results", "请检查恢复结果")
            alert.informativeText = message
            alert.runModal()
        }
    }

    /// Main thread only. An extra click while a tab is opening must not launch it twice.
    private static var active = Set<UUID>()
    typealias Launcher = (Entry, @escaping (Outcome) -> Void) -> Void

    static func open(_ entries: [Entry], markHistory: Bool = true, historyIDs: Set<UUID>? = nil,
                     launcher: @escaping Launcher = launch, completion: @escaping (Report) -> Void) {
        let pending = entries.filter { active.insert($0.id).inserted }
        guard !pending.isEmpty else { completion(Report()); return }
        var report = Report()
        for (index, entry) in pending.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.4) {
                launcher(entry) { result in
                    active.remove(entry.id)
                    if result == .confirmed, markHistory, historyIDs?.contains(entry.id) != false {
                        History.markReopened(entry: entry.id)
                    }
                    report.results.append(result)
                    if report.results.count == pending.count { completion(report) }
                }
            }
        }
    }

    struct Files {
        let command: URL
        let status: URL
        let tty: URL

        init(directory: URL = Paths.launch) {
            let base = directory.appendingPathComponent(UUID().uuidString)
            command = base.appendingPathExtension("command")
            status = base.appendingPathExtension("status")
            tty = base.appendingPathExtension("tty")
        }

        func script(for entry: Entry) -> String {
            // The CLI still runs in the user's interactive login shell (aliases, PATH).
            // The outer zsh reports completion separately from the placement file.
            var lines = [
                "#!/bin/zsh", "mode=$(umask)", "umask 077", "report=\(shellQuote(status.path))",
                "if ! cd -- \(shellQuote(entry.cwd)); then",
                "  print -r -- folder > \"$report\"",
                "  echo 'ReTerm: folder unavailable.'", "  exit 1", "fi",
                "device=$(/usr/bin/tty) || exit 1",
                "print -r -- \"$device\" > \(shellQuote(tty.path))",
                "print -r -- \"$device\" > \"$report\"",
                "umask \"$mode\"", "clear"
            ]
            if entry.isSession {
                let id = entry.sessionId.flatMap { isValidSessionId($0) ? $0 : nil }
                let resume: String
                switch entry.kind {
                case "agy":
                    resume = id.flatMap { Antigravity.validID($0) ? "agy --conversation \($0)" : nil } ?? "agy"
                case "codex":
                    resume = "codex resume" + (id.map { " \($0)" } ?? "")
                default:
                    resume = "claude --resume \(id ?? "")"
                }
                lines += [
                    "\"${SHELL:-/bin/zsh}\" -lic \(shellQuote(resume))",
                    "rc=$?",
                    "if [[ -f \"$report\" ]]; then",
                    "  if (( rc != 0 )); then print -r -- failed > \"$report\"",
                    "  else print -r -- ended > \"$report\"; fi",
                    "fi"
                ]
            }
            lines.append("exec \"${SHELL:-/bin/zsh}\" -l")
            return lines.joined(separator: "\n") + "\n"
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: command)
            try? FileManager.default.removeItem(at: status)
            // Placement may still be waiting for its next timer tick.
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { try? FileManager.default.removeItem(at: tty) }
        }
    }

    static func preflight(_ entry: Entry, hasCommand: (String) -> Bool = commandAvailable) -> Outcome? {
        var directory: ObjCBool = false
        guard entry.cwd.hasPrefix("/"), !entry.cwd.utf8.contains(0),
              FileManager.default.fileExists(atPath: entry.cwd, isDirectory: &directory), directory.boolValue,
              FileManager.default.isExecutableFile(atPath: entry.cwd) else { return .missingFolder }
        if !entry.isSession { return nil }
        if entry.kind == "agy" {
            if let id = entry.sessionId, !Antigravity.validID(id) { return .invalidSession }
        } else {
            guard entry.kind == "codex" || entry.kind == "claude",
                  entry.sessionId.map({ isValidSessionId($0) && !$0.hasPrefix("-") }) ?? (entry.kind == "codex") else {
                return .invalidSession
            }
        }
        return hasCommand(entry.kind) ? nil : .missingCommand(entry.kind)
    }

    /// Run only a fixed lookup, with no output collected. Never block the main thread
    /// waiting for shell startup files or a prompt.
    private static func commandAvailable(_ command: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-lic", "command -v \(command)"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in ended.signal() }
        do { try p.run() } catch { return false }
        guard ended.wait(timeout: .now() + 5) == .success else {
            if p.isRunning { p.terminate() }
            return false
        }
        return p.terminationStatus == 0
    }

    private static func launch(_ entry: Entry, completion: @escaping (Outcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let failure = preflight(entry) {
                DispatchQueue.main.async { completion(failure) }
                return
            }
            let files = Files()
            do {
                try files.script(for: entry).write(to: files.command, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: files.command.path)
            } catch {
                files.cleanup()
                DispatchQueue.main.async { completion(.launchFailed) }
                return
            }
            DispatchQueue.main.async {
                let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
                NSWorkspace.shared.open([files.command], withApplicationAt: terminal, configuration: .init()) { app, error in
                    DispatchQueue.main.async {
                        guard app != nil, error == nil else {
                            files.cleanup()
                            completion(.launchFailed)
                            return
                        }
                        poll(entry, files: files, deadline: .now() + 15, completion: completion)
                        if let bounds = entry.bounds, isOnScreen(bounds) {
                            Placement.place(reportFile: files.tty, saved: bounds)
                        }
                    }
                }
            }
        }
    }

    private static func poll(_ entry: Entry, files: Files, deadline: DispatchTime, completion: @escaping (Outcome) -> Void) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
            let text = (try? String(contentsOf: files.status, encoding: .utf8)) ?? ""
            if let result = outcome(entry, status: text, expired: .now() >= deadline) {
                files.cleanup()
                DispatchQueue.main.async { completion(result) }
            } else {
                poll(entry, files: files, deadline: deadline, completion: completion)
            }
        }
    }

    static func outcome(_ entry: Entry, status: String, expired: Bool,
                        matches: (Entry, String) -> Bool = matchesProcess) -> Outcome? {
        let value = status.trimmingCharacters(in: .whitespacesAndNewlines)
        switch value {
        case "folder": return .missingFolder
        case "failed": return .commandFailed
        case "ended": return .unverified
        default: break
        }
        if value.hasPrefix("/dev/") {
            let tty = String(value.dropFirst(5))
            if isValidTty(tty), matches(entry, tty) {
                if entry.kind == "agy" { return entry.sessionId == nil ? .agyFresh : .agyRequested }
                return entry.kind == "codex" && entry.sessionId == nil ? .picker : .confirmed
            }
        }
        return expired ? .unverified : nil
    }

    private static func matchesProcess(_ entry: Entry, tty: String) -> Bool {
        let procs = processTable().filter { $0.tty == tty }
        switch entry.kind {
        case "claude":
            return sessionRecords().contains { record in
                record.sessionId == entry.sessionId && record.isInteractive &&
                procs.contains { $0.pid == record.pid } && isLive(record)
            }
        case "agy":
            // Only the foreground command and folder are observable, never the active chat.
            let expected = URL(fileURLWithPath: entry.cwd).resolvingSymlinksInPath()
            return procs.contains { proc in
                guard let cli = Antigravity.detect(proc), cli.conversation == entry.sessionId,
                      let path = workingDirectory(of: proc.pid) else { return false }
                return URL(fileURLWithPath: path).resolvingSymlinksInPath() == expected
            }
        case "codex":
            // A command line saying "resume ID" is an intention, not confirmation.
            return procs.contains { proc in
                guard (proc.comm as NSString).lastPathComponent == "codex" else { return false }
                guard let id = entry.sessionId else { return true }
                return Codex.openSessionId(of: proc.pid) == id
            }
        default:
            let expected = URL(fileURLWithPath: entry.cwd).resolvingSymlinksInPath()
            let shell = ((ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh") as NSString).lastPathComponent
            return procs.contains { proc in
                let name = ((executablePath(proc.pid) ?? proc.comm) as NSString).lastPathComponent
                guard name == shell || name == "-" + shell, let path = workingDirectory(of: proc.pid) else { return false }
                return URL(fileURLWithPath: path).resolvingSymlinksInPath() == expected
            }
        }
    }
}
