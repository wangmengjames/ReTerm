import AppKit
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let model = PanelModel()
    private var updateTimer: Timer?
    private var badgeTimer: Timer?
    private var panelTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "arrow.uturn.backward.square", accessibilityDescription: "ReTerm")
            button.imagePosition = .imageOnly
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        model.handle = { [weak self] action in self?.handle(action) }
        let host = NSHostingController(rootView: PanelView(model: model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self
        cleanLaunchFolder()

        HotKey.action = { [weak self] in self?.reopenLastClosed() }
        model.shortcutActive = HotKey.register()
        ManageWindowController.shared.onChange = { [weak self] in self?.model.reload() }
        ManageWindowController.shared.hideTitles = { [weak self] in self?.model.hideTitles ?? false }
        Tracker.shared.onRecorded = { [weak self] in self?.model.reload() }
        Tracker.shared.start()
        model.usage.changed = { [weak self] in self?.refreshBadge() }
        model.usage.start()

        // Keep the tooltip and any selected counters current.
        refreshBadge()
        let badge = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshBadge() }
        RunLoop.main.add(badge, forMode: .common)
        badgeTimer = badge

        // First-time users who have no saved work should immediately see a way in.
        if !model.dismissedWelcome, !FileManager.default.fileExists(atPath: Paths.history.path),
           model.usage.enabled.isEmpty, Pins.load().isEmpty {
            DispatchQueue.main.async { [weak self] in
                if let self, !self.popover.isShown { self.togglePanel(nil) }
            }
        }
        // Quietly look for a new version at most once a day.
        checkQuietlyIfDue()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.checkQuietlyIfDue()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model.usage.saveActivity() }

    // Opening ReTerm again from Spotlight or Finder also brings up the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard statusItem != nil, !popover.isShown, !flag else { return true }
        togglePanel(nil)
        return true
    }

    // MARK: Panel

    @objc private func togglePanel(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let button = statusItem.button else { return }
        Tracker.shared.checkNow()
        model.reload()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        // Statuses change while the panel is open; keep them current.
        panelTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.model.reload() }
        RunLoop.main.add(timer, forMode: .common)
        panelTimer = timer
    }

    func popoverDidClose(_ notification: Notification) {
        panelTimer?.invalidate()
        panelTimer = nil
    }

    private func closePanel() {
        if popover.isShown { popover.performClose(nil) }
    }

    private func handle(_ action: PanelAction) {
        switch action {
        case .jump(let session):
            closePanel()
            jump(to: session.jump)
        case .finish(let session):
            finish(session)
        case .reopen(let snapshot, let entry):
            reopenEntry(snapshot: snapshot, entry: entry)
        case .reopenAll(let snapshot):
            reopenAll(snapshot: snapshot)
        case .reopenPin(let entry):
            if let pinned = Pins.load().first(where: { $0.id == entry }) { restore([pinned], markHistory: false) }
        case .reopenLast:
            closePanel()
            reopenLastClosed()
        case .manage:
            closePanel()
            ManageWindowController.shared.show()
        case .saveAndClose:
            closePanel()
            saveAndClose()
        case .updateTool(let tool):
            closePanel()
            update(tool)
        case .focusTab(let tty):
            closePanel()
            if isValidTty(tty) { jump(to: .terminal(app: "Terminal", tty: "/dev/" + tty)) }
        case .saveOnly:
            saveOnly()
        case .installUpdate:
            closePanel()
            installAvailableUpdate()
        case .checkForUpdates:
            closePanel()
            checkForUpdates()
        case .manageUsage:
            closePanel()
            UsageSettingsWindow.shared.show(monitor: model.usage, connect: { [weak self] in
                self?.model.usage.connectCursor()
            }, setupWeb: { [weak self] in self?.setupGeminiWeb() })
        case .toggleLaunchAtLogin:
            toggleLogin()
        case .toggleHideTitles:
            let hide = !model.hideTitles
            UserDefaults.standard.set(hide, forKey: PanelModel.hideTitlesKey)
            model.hideTitles = hide
            ManageWindowController.shared.settingsChanged()
        case .toggleAutoRecord:
            let on = !Tracker.enabled
            Tracker.enabled = on
            model.autoRecord = on
            if on { Tracker.shared.start() } else { Tracker.shared.stop() }
        case .setLanguage(let language):
            Lang.setting = language
            model.language = language
            ManageWindowController.shared.languageChanged()
        case .clearHistory:
            closePanel()
            clearHistory()
        case .quit:
            NSApp.terminate(nil)
        }
        model.reload()
        refreshBadge()
    }

    private func refreshBadge() {
        let waiting = waitingSessionCount()
        guard let button = statusItem.button else { return }
        model.usage.applyBadge(waiting: waiting, to: statusItem)
        let sessions = waiting == 0 ? "ReTerm"
            : L("ReTerm: \(waiting) Claude session\(waiting == 1 ? " needs" : "s need") you",
                "ReTerm：\(waiting) 个 Claude 会话需要你处理")
        let tip = [sessions, model.usage.toolTip].filter { !$0.isEmpty }.joined(separator: "\n")
        if button.toolTip != tip { button.toolTip = tip }
    }

    private func setupGeminiWeb() {
        let alert = NSAlert()
        alert.messageText = L("Gemini web usage", "Gemini 网页版用量")
        alert.informativeText = L(
            "Load the GeminiBridge folder in Chrome → Extensions → Developer mode → Load unpacked. If already installed, reload the extension in Chrome after setup. Click the extension to start or stop five-minute checks. It opens the usage page in a temporary background tab and sends only the readings to ReTerm.",
            "在 Chrome 的扩展程序页面开启开发者模式，点「加载已解压的扩展程序」，选择 GeminiBridge 文件夹。已安装过的扩展请在设置后重新加载。点击扩展图标开始或停止每 5 分钟一次的检查。它会在临时后台标签页打开用量页，只向 ReTerm 发送额度和重置时间。")
        alert.addButton(withTitle: L("Set Up & Show Folder", "设置并显示文件夹"))
        alert.addButton(withTitle: L("Open Usage Page", "打开用量页"))
        alert.addButton(withTitle: L("Cancel", "取消"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard let exe = Bundle.main.executablePath, let dir = Bundle.main.resourceURL?.appendingPathComponent("GeminiBridge") else { return }
            do {
                let installed = try GeminiWeb.install(from: dir, executable: exe)
                if !model.usage.enabled.contains(.web) { model.usage.setEnabled(.web, true) }
                NSWorkspace.shared.activateFileViewerSelecting([installed])
            } catch {
                inform(L("Could not set up Chrome", "无法设置 Chrome"), error.localizedDescription)
            }
        case .alertSecondButtonReturn: NSWorkspace.shared.open(UsageProvider.web.dashboard)
        default: break
        }
    }

    // MARK: Live sessions

    private func jump(to target: Jump) {
        switch bringForward(target) {
        case .done:
            break
        case .automationDenied(let app):
            NSApp.activate(ignoringOtherApps: true)
            explainAutomation(app: app, consequence: "")
        case .failed(let message):
            NSApp.activate(ignoringOtherApps: true)
            inform(L("Could not bring that session forward", "没能跳到这个会话"), message)
        }
    }

    private func finish(_ session: LiveSession, anyway: Bool = false) {
        guard model.isFinishable(session) else { return }
        let name = model.shown(session.title, cwd: session.cwd)
        do {
            // Only a session that has finished its turn closes without asking; the check uses the
            // same reading of its status as the step that ends it.
            let result = try finishTerminalSession(sessionId: session.sessionId, allowUnfinished: anyway)
            // Show it moving to Finished straight away; the rescan confirms it once the window has closed.
            model.live.removeAll { $0.sessionId == session.sessionId }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                completeFinish(result)
                self?.model.reload()
                self?.refreshBadge()
            }
        } catch FinishError.notFinished(let status) {
            closePanel()
            NSApp.activate(ignoringOtherApps: true)
            let word = LiveStatus(rawValue: status).map { statusText(LiveSession(
                pid: session.pid, sessionId: session.sessionId, title: session.title, cwd: session.cwd, status: $0,
                waitingFor: session.waitingFor, statusSince: nil, hostKind: session.hostKind, hostLabel: session.hostLabel,
                hostDetail: nil, jump: session.jump)) } ?? status
            let alert = NSAlert()
            alert.messageText = L("“\(name)” is not finished", "“\(name)”还没结束")
            alert.informativeText = L(
                "It is \(word.lowercased()) and will be interrupted. It is kept under Finished, so you can reopen it later.",
                "它现在的状态是“\(word)”，会被中断。它会保存在“完成”里，之后可以重新打开。")
            alert.alertStyle = .warning
            alert.addButton(withTitle: L("Finish Anyway", "仍然完成"))
            alert.addButton(withTitle: L("Cancel", "取消"))
            if alert.runModal() == .alertFirstButtonReturn { finish(session, anyway: true) }
        } catch FinishError.gone {
            closePanel()
            NSApp.activate(ignoringOtherApps: true)
            inform(L("That session has already ended", "这个会话已经结束了"), L("Nothing was saved or closed.", "没有保存或关闭任何东西。"))
        } catch FinishError.automationDenied {
            closePanel()
            NSApp.activate(ignoringOtherApps: true)
            explainAutomation(app: "Terminal", consequence: L("\n\nNothing was closed.", "\n\n没有关闭任何东西。"))
        } catch FinishError.notSaved {
            closePanel()
            NSApp.activate(ignoringOtherApps: true)
            inform(L("The session could not be saved", "没能保存这个会话"), L("Nothing was closed.", "没有关闭任何东西。"))
        } catch {
            closePanel()
            NSApp.activate(ignoringOtherApps: true)
            inform(L("Could not talk to Terminal", "没能和 Terminal 通信"), "\(error)" + L("\n\nNothing was closed.", "\n\n没有关闭任何东西。"))
        }
    }

    // MARK: Updates

    private func checkQuietlyIfDue() {
        let last = UserDefaults.standard.double(forKey: Updater.lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 86400 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Updater.lastCheckKey)
        Updater.fetchLatest { [weak self] result in
            if case .success(let release) = result, Updater.isNewer(release.version, than: Updater.currentVersion) {
                self?.model.update = release
            }
        }
    }

    private func checkForUpdates() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Updater.lastCheckKey)
        Updater.fetchLatest { [weak self] result in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            switch result {
            case .failure(let error):
                self.inform(L("Could not check for updates", "没能检查更新"), error.localizedDescription)
            case .success(let release):
                if Updater.isNewer(release.version, than: Updater.currentVersion) {
                    self.model.update = release
                    self.offer(release)
                } else {
                    self.model.update = nil
                    self.inform(L("ReTerm is up to date", "ReTerm 已是最新版"),
                                L("You have version \(Updater.currentVersion), the latest release.",
                                  "你的版本 \(Updater.currentVersion) 就是最新发布的版本。"))
                }
            }
        }
    }

    private func installAvailableUpdate() {
        guard let release = model.update else { return }
        NSApp.activate(ignoringOtherApps: true)
        offer(release)
    }

    private func offer(_ release: Updater.Release) {
        let alert = NSAlert()
        alert.messageText = L("ReTerm \(release.version) is available", "ReTerm \(release.version) 可以更新了")
        let notes = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        alert.informativeText = L("You have \(Updater.currentVersion).", "你现在的版本是 \(Updater.currentVersion)。")
            + (notes.isEmpty ? "" : "\n\n" + String(notes.prefix(600)))
            + L("\n\nYour saved windows are kept. macOS may ask once more for permission to control Terminal after updating.",
                "\n\n已保存的窗口会保留。更新后 macOS 可能会再问一次是否允许控制 Terminal。")
        alert.addButton(withTitle: L("Update and Relaunch", "更新并重启"))
        alert.addButton(withTitle: L("View on GitHub", "在 GitHub 上查看"))
        alert.addButton(withTitle: L("Later", "以后再说"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Updater.install(release) { [weak self] result in
                switch result {
                case .success(let bundle):
                    Updater.relaunch(bundle)
                case .failure(let error):
                    NSApp.activate(ignoringOtherApps: true)
                    self?.inform(L("Update failed", "更新失败"), error.localizedDescription
                                 + L("\n\nYou can download it from the GitHub page instead.", "\n\n可以改从 GitHub 页面下载。"))
                }
            }
        case .alertSecondButtonReturn:
            if let url = URL(string: release.html_url) { NSWorkspace.shared.open(url) }
        default:
            break
        }
    }

    private func inform(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    // MARK: Save, close, reopen

    private func saveOnly() {
        let entries = withBounds(detectTerminalTabs())
        guard !entries.isEmpty else { return }
        if History.add(Snapshot(closed: false, entries: entries)) {
            model.snapshotSaved = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.model.snapshotSaved = false }
        } else {
            closePanel()
            NSApp.activate(ignoringOtherApps: true)
            inform(L("The snapshot could not be saved", "没能保存快照"),
                   L("Check that ~/Library/Application Support/ReTerm is writable.", "请检查 ~/Library/Application Support/ReTerm 是否可写。"))
        }
    }

    private func saveAndClose() {
        let available = detectTerminalTabs()
        guard !available.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        let entries = TerminalReview.choose(available, hidden: model.hideTitles)
        guard !entries.isEmpty else { return }

        // Ask Terminal which windows to close before anything is terminated,
        // so a missing Automation permission stops the whole operation.
        let ids: [Int]
        do {
            ids = try windowIds(coveredBy: entries.map(\.tty))
        } catch CloseError.automationDenied {
            explainAutomation(app: "Terminal", consequence: L("\n\nNothing was closed.", "\n\n没有关闭任何东西。"))
            return
        } catch {
            inform(L("Could not talk to Terminal", "没能和 Terminal 通信"), "\(error)" + L("\n\nNothing was closed.", "\n\n没有关闭任何东西。"))
            return
        }

        let snapshot = Snapshot(closed: true, entries: withBounds(entries))
        guard TerminalReview.stillMatches(entries, current: detectTerminalTabs()) else {
            inform(L("The tabs have changed", "标签页有变化"),
                   L("Nothing was closed. Review the current tabs and try again.", "没有关闭任何标签页。请重新查看后再试。"))
            return
        }
        guard History.add(snapshot) else {
            inform(L("The snapshot could not be saved", "没能保存快照"), L("Nothing was closed.", "没有关闭任何东西。"))
            return
        }
        Tracker.shared.suppress(sessionIds: entries.compactMap(\.sessionId))
        hangUp(ttys: entries.map(\.tty))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            // Don't close a window that gained an unrelated tab in the meantime.
            guard !ids.isEmpty, let stillCovered = try? windowIds(coveredBy: entries.map(\.tty)) else { return }
            closeWindows(ids: stillCovered.filter { ids.contains($0) })
        }
    }

    private func clearHistory() {
        let count = History.load().reduce(0) { $0 + $1.entries.count }
        guard count > 0 else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Delete all \(count) history entries?", "清空全部 \(count) 条历史记录？")
        alert.informativeText = L("This cannot be undone. Pinned entries, active tabs and the original AI conversations will be kept.",
                                  "此操作无法撤销。置顶项目、已打开的标签页和原始 AI 对话都会保留。")
        alert.addButton(withTitle: L("Cancel", "取消"))
        alert.addButton(withTitle: L("Clear History", "清空历史")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        if !History.save([]) {
            inform(L("Could not clear history", "无法清空历史"), L("Check write access to the ReTerm folder.", "请检查 ReTerm 文件夹的写入权限。"))
        }
    }

    // Tool maintenance does not invoke tab detection, window automation or recovery.
    private func update(_ tool: CommandLineTool) {
        guard model.updatingTool == nil else { return }
        model.updatingTool = tool
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let route = tool.locate()
            DispatchQueue.main.async { [weak self] in self?.offerToolUpdate(tool, route: route) }
        }
    }

    private func offerToolUpdate(_ tool: CommandLineTool, route: CommandLineTool.Route) {
        NSApp.activate(ignoringOtherApps: true)
        model.updatingTool = nil
        let alert = NSAlert()
        alert.messageText = L("Update \(tool.name)?", "更新 \(tool.name)？")
        switch route {
        case .missing:
            inform(L("\(tool.name) CLI not found", "未找到 \(tool.name) 命令行工具"),
                   L("Install \(tool.rawValue) or check your login shell’s PATH.", "请先安装 \(tool.rawValue)，或检查登录 shell 的 PATH。"))
        case .unsupported:
            inform(tool.name, L("This installation does not advertise an update command. Use the original installer or package manager.",
                                "当前安装版本未提供更新命令，请使用原安装程序或软件包管理器更新。"))
        case .managed(let app):
            let name = app.deletingPathExtension().lastPathComponent
            alert.informativeText = L("This CLI comes with \(name). Check for updates in \(name) to update both together.",
                                      "此命令行工具由 \(name) 提供。请在 \(name) 中检查更新，一并升级内置工具。")
            alert.addButton(withTitle: L("Open \(name)", "打开 \(name)"))
            alert.addButton(withTitle: L("Cancel", "取消"))
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(app) }
        case .standalone(let path):
            alert.informativeText = L("Run “\(tool.command)” now? ReTerm will leave every Terminal tab open. Save active work first.",
                                      "现在运行“\(tool.command)”？ReTerm 会保留所有 Terminal 标签页，请先保存正在进行的工作。")
            if tool == .codex {
                alert.informativeText += L("\n\nCodex may restart its own server and interrupt active or queued tasks.",
                                           "\n\nCodex 可能重启自己的后台服务，中断运行中或排队的任务。")
                alert.alertStyle = .warning
            }
            alert.addButton(withTitle: L("Cancel", "取消"))
            alert.addButton(withTitle: L("Update \(tool.name)", "更新 \(tool.name)"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            model.updatingTool = tool
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = tool.install(at: path)
                DispatchQueue.main.async { [weak self] in
                    self?.model.updatingTool = nil
                    NSApp.activate(ignoringOtherApps: true)
                    self?.inform(result.ok ? L("\(tool.name) update finished", "\(tool.name) 更新检查完成")
                                           : L("Could not update \(tool.name)", "\(tool.name) 更新失败"),
                                 result.message.isEmpty ? L("No tabs were closed.", "未关闭任何标签页。") : result.message)
                }
            }
        }
    }

    private func explainAutomation(app: String, consequence: String) {
        let alert = NSAlert()
        alert.messageText = L("ReTerm needs permission to control \(app)", "ReTerm 需要控制 \(app) 的权限")
        alert.informativeText = L("Open System Settings › Privacy & Security › Automation and turn on \(app) under ReTerm, then try again.",
                                  "打开“系统设置 › 隐私与安全性 › 自动化”，在 ReTerm 下面打开 \(app)，然后再试一次。") + consequence
        alert.addButton(withTitle: L("Open System Settings", "打开系统设置"))
        alert.addButton(withTitle: L("Cancel", "取消"))
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    private func reopenEntry(snapshot sid: UUID, entry eid: UUID) {
        guard let entry = History.load().first(where: { $0.id == sid })?.entries.first(where: { $0.id == eid }) else { return }
        restore([entry])
    }

    /// The shortcut: brings back the most recently closed entry that has not been reopened yet.
    private func reopenLastClosed() {
        // A window closed a moment ago must already count.
        Tracker.shared.checkNow()
        guard let entry = History.lastClosed() else {
            NSSound.beep()
            return
        }
        restore([entry])
        model.reload()
    }

    private func reopenAll(snapshot sid: UUID) {
        guard let snapshot = History.load().first(where: { $0.id == sid }) else { return }
        restore(snapshot.entries.filter { !$0.reopened })
    }

    private func restore(_ entries: [Entry], markHistory: Bool = true) {
        let pending = entries.filter { !model.restoring.contains($0.id) }
        guard !pending.isEmpty else { return }
        model.restoring.formUnion(pending.map(\.id))
        Recovery.open(pending, markHistory: markHistory) { [weak self] report in
            self?.model.restoring.subtract(pending.map(\.id))
            self?.model.reload()
            if report.unverified + report.failed > 0 { self?.closePanel(); report.presentIssues() }
        }
    }

    private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            closePanel()
            NSApp.activate(ignoringOtherApps: true)
            inform(L("Could not change Launch at Login", "没能更改“登录时启动”"), error.localizedDescription)
        }
    }
}
