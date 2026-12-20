import AppKit

/// Claude Code owns authentication. The only persisted status-line fields are
/// two numeric rate limits, their reset dates and the observation time.
enum ClaudeCodeUsage {
    private static var snapshot: URL { Paths.support.appendingPathComponent("claude-code-quota.json") }

    static func plan() -> String? {
        let result = runInUserShell("claude auth status --json", timeout: 8)
        guard result.status == 0, let obj = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any],
              obj["loggedIn"] as? Bool == true, let type = obj["subscriptionType"] as? String else { return nil }
        return ["free": "Free", "pro": "Pro", "max": "Max", "team": "Team",
                "enterprise": "Enterprise"][type.lowercased()]
    }

    struct Status: Decodable {
        struct Period: Decodable {
            let used_percentage: Double
            let resets_at: Double?
        }
        struct Limits: Decodable {
            let five_hour: Period?
            let seven_day: Period?
        }
        let rate_limits: Limits?
    }

    static func parse(_ data: Data, at now: Date) -> UsageReading? {
        guard data.count <= 2_000_000,
              let limits = try? JSONDecoder().decode(Status.self, from: data).rate_limits else { return nil }
        var windows = [UsageWindow]()
        for (key, value) in [("5h", limits.five_hour), ("7d", limits.seven_day)] {
            guard let value, (0...100).contains(value.used_percentage) else { continue }
            let reset = value.resets_at.map { Date(timeIntervalSince1970: $0) }
            windows.append(UsageWindow(label: key, remaining: 100 - value.used_percentage, reset: reset))
        }
        return UsageReading(plan: nil, sampled: now, windows: windows).current(at: now)
    }

    static func receive(forward: Bool) {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        if forward { FileHandle.standardOutput.write(data) }
        guard UsageProvider.claudeCode.enabled else { return }
        guard let reading = parse(data, at: Date()) else {
            try? FileManager.default.removeItem(at: snapshot)
            return
        }
        try? JSONEncoder().encode(reading).write(to: snapshot, options: .atomic)
        if !forward {
            print("Claude Code · " + reading.windows.map { "\($0.label) \($0.percent)" }.joined(separator: " · ") +
                  L(" remaining", " 剩余"))
        }
    }

    static func read() -> UsageReading? {
        guard let data = try? Data(contentsOf: snapshot), data.count < 2048,
              let reading = try? JSONDecoder().decode(UsageReading.self, from: data),
              reading.windows.allSatisfy({ ["5h", "7d"].contains($0.label) && (0...100).contains($0.remaining) }) else { return nil }
        return reading.current(at: Date())
    }

    private static var settings: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap {
            $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil
        } ?? home.appendingPathComponent(".claude")
        return dir.appendingPathComponent("settings.json")
    }

    private static let prefix = "# ReTerm quota v1\n"
    static var connected: Bool {
        guard let data = try? Data(contentsOf: settings),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let line = json["statusLine"] as? [String: Any],
              let command = line["command"] as? String else { return false }
        return command.hasPrefix(prefix)
    }

    enum SetupError: Error { case unsupported, changed }

    // The original command is embedded intact in the wrapper. Only undo a
    // wrapper we own. Leave manually edited lines and unrelated keys alone.
    static func updated(_ original: Data, executable: String, disconnect: Bool) throws -> Data {
        guard var root = try JSONSerialization.jsonObject(with: original) as? [String: Any] else { throw SetupError.unsupported }
        var line = root["statusLine"] as? [String: Any] ?? [:]
        let command = line["command"] as? String
        let pipe = " | (\n"
        if disconnect {
            guard let command, command.hasPrefix(prefix) else { throw SetupError.changed }
            if let split = command.range(of: pipe), command.hasSuffix("\n)") {
                line["command"] = String(command[split.upperBound...].dropLast(2))
                root["statusLine"] = line
            } else if command.hasSuffix(" --claude-status; fi") {
                root.removeValue(forKey: "statusLine")
            } else { throw SetupError.changed }
        } else {
            guard command?.hasPrefix(prefix) != true else { throw SetupError.changed }
            let exe = shellQuote(executable)
            let start = prefix + "if [ -x " + exe + " ]; then " + exe + " --claude-status"
            if let command, !command.isEmpty, line["type"] as? String == "command" {
                line["command"] = start + " --forward; else /bin/cat; fi" + pipe + command + "\n)"
            } else if root["statusLine"] == nil {
                line = ["type": "command", "command": start + "; fi"]
            } else { throw SetupError.unsupported }
            root["statusLine"] = line
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func configure() {
        let disconnect = connected
        let alert = NSAlert()
        alert.messageText = disconnect ? L("Disconnect the Claude Code status line?", "断开 Claude Code 状态栏？")
                                       : L("Connect the Claude Code status line?", "连接 Claude Code 状态栏？")
        alert.informativeText = disconnect
            ? L("Restore your previous status line and remove the local quota reading. Restart Claude Code to apply.",
                "恢复之前的状态栏并移除本地额度读数。重启 Claude Code 后生效。")
            : L("This edits statusLine in Claude Code settings.json. Your existing HUD keeps receiving its original input. Only quota percentages, reset times and sample time are saved. Restart Claude Code and use it normally to receive limits.",
                "这会修改 Claude Code 的 settings.json 中的 statusLine。已有 HUD 仍会收到原始输入。仅保存额度百分比、重置和采样时间。重启 Claude Code 后正常使用，即可接收它提供的额度。")
        alert.addButton(withTitle: L("Cancel", "取消"))
        alert.addButton(withTitle: disconnect ? L("Disconnect", "断开连接") : L("Connect", "连接"))
        guard alert.runModal() == .alertSecondButtonReturn, let executable = Bundle.main.executablePath else { return }
        do {
            let fm = FileManager.default
            let file = settings
            let exists = fm.fileExists(atPath: file.path)
            if exists {
                guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw SetupError.unsupported }
            } else {
                guard fm.fileExists(atPath: file.deletingLastPathComponent().path) else { throw SetupError.unsupported }
            }
            let before = exists ? try Data(contentsOf: file) : Data("{}".utf8)
            let after = try updated(before, executable: executable, disconnect: disconnect)
            if exists {
                guard try Data(contentsOf: file) == before else { throw SetupError.changed }
                try after.write(to: file, options: .atomic)
            } else {
                try after.write(to: file, options: .withoutOverwriting)
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            try? fm.removeItem(at: snapshot)
        } catch {
            let message = NSAlert()
            message.messageText = L("Check Claude Code settings", "请检查 Claude Code 设置")
            message.informativeText = L("ReTerm needs a writable JSON settings file with a standard command status line or no status line. Check the file before retrying.",
                                        "需要可写的 JSON 配置文件，且状态栏为普通命令或未设置。请检查配置文件后再试。")
            message.runModal()
        }
    }
}
