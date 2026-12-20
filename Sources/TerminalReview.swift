import AppKit

/// Confirm the actual set of Terminal tabs. Never try to restart an arbitrary command.
struct TerminalReview {
    static func summary(_ entry: Entry) -> String {
        switch entry.kind {
        case "claude":
            return entry.status == "idle" ? "Claude Code" : L("Claude Code · May interrupt work", "Claude Code · 可能中断任务")
        case "agy":
            return entry.sessionId == nil ? L("Antigravity · New session", "Antigravity · 新开会话") : L("Antigravity · Verify on resume", "Antigravity · 恢复后需核对")
        case "codex":
            return entry.sessionId == nil ? L("Codex · Session picker", "Codex · 需重新选择会话") : "Codex"
        default:
            return L("Shell · Folder only", "终端 · 仅恢复目录")
        }
    }

    static func choose(_ entries: [Entry], hidden: Bool) -> [Entry] {
        let alert = NSAlert()
        alert.messageText = L("Which Terminal tabs should close?", "要保存并关闭哪些 Terminal 标签页？")
        alert.informativeText = L(
            "Closing a tab interrupts its processes, including servers and Codex tasks. Shells reopen in their folder. Commands and scrollback cannot be restored. Unchecked tabs stay open.",
            "关闭标签页会中断正在运行的进程，包括本地服务和 Codex 任务。普通终端只能重开目录，无法恢复命令和滚动记录。未勾选的标签页保持打开。")
        alert.alertStyle = .warning
        let width: CGFloat = 390
        let row: CGFloat = 46
        let height = CGFloat(entries.count) * row
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: min(height, 276)))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let stack = NSView(frame: NSRect(x: 0, y: 0, width: width - 18, height: height))
        var checks = [NSButton]()
        for (index, entry) in entries.enumerated() {
            let y = height - CGFloat(index + 1) * row
            let name = hidden ? L("Tab \(index + 1)", "标签页 \(index + 1)") : entry.title
            let button = NSButton(checkboxWithTitle: name, target: nil, action: nil)
            button.frame = NSRect(x: 1, y: y + 21, width: width - 25, height: 22)
            button.cell?.lineBreakMode = .byTruncatingTail
            button.state = .on
            stack.addSubview(button)
            checks.append(button)
            let sub = NSTextField(labelWithString: "\(summary(entry)) · \(entry.tty)")
            sub.textColor = .secondaryLabelColor
            sub.font = .systemFont(ofSize: 11)
            sub.frame = NSRect(x: 22, y: y + 3, width: width - 42, height: 17)
            stack.addSubview(sub)
        }
        scroll.documentView = stack
        stack.scroll(NSPoint(x: 0, y: max(0, height - scroll.frame.height)))
        alert.accessoryView = scroll
        alert.addButton(withTitle: L("Cancel", "取消"))
        let close = alert.addButton(withTitle: L("Save & Close Selected", "保存并关闭所选项"))
        close.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return [] }
        return zip(entries, checks).compactMap { $1.state == .on ? $0 : nil }
    }

    /// An unrelated tab may have appeared since confirmation. Never widen the target set.
    static func stillMatches(_ selection: [Entry], current: [Entry]) -> Bool {
        !selection.isEmpty && selection.allSatisfy { entry in
            isValidTty(entry.tty) && current.contains {
                $0.tty == entry.tty && $0.cwd == entry.cwd && $0.kind == entry.kind &&
                $0.sessionId == entry.sessionId && !(entry.status == "idle" && $0.status != "idle")
            }
        }
    }
}
