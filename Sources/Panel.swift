import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Model

/// What a click in the panel asks for; AppDelegate carries it out.
enum PanelAction {
    case jump(LiveSession)
    case finish(LiveSession)
    case reopen(snapshot: UUID, entry: UUID)
    case reopenAll(snapshot: UUID)
    case reopenPin(entry: UUID)
    case reopenLast
    case manage
    case saveAndClose
    case updateTool(CommandLineTool)
    case focusTab(String)
    case saveOnly
    case installUpdate
    case checkForUpdates
    case manageUsage
    case toggleLaunchAtLogin
    case toggleHideTitles
    case toggleAutoRecord
    case setLanguage(AppLanguage)
    case clearHistory
    case quit
}

final class PanelModel: ObservableObject {
    let usage: UsageMonitor

    init(usage: UsageMonitor = UsageMonitor()) { self.usage = usage }
    static let hideTitlesKey = "hideSessionTitles"

    @Published var live: [LiveSession] = []
    @Published var toolTabs: [Entry] = []
    @Published var history: [Snapshot] = []
    @Published var pins: [Entry] = []
    @Published var openTabs = 0
    @Published var restoring = Set<UUID>()
    @Published var dismissedWelcome = UserDefaults.standard.bool(forKey: "welcomeDismissed")
    @Published var tryingExample = false
    @Published var demoRestored = false
    @Published var showRecent = false
    @Published var snapshotSaved = false
    var shortcutActive = true

    func dismissWelcome() {
        dismissedWelcome = true
        UserDefaults.standard.set(true, forKey: "welcomeDismissed")
    }

    var lastClosedID: UUID? {
        history.lazy.filter { $0.closed }.compactMap { $0.entries.first { !$0.reopened } }.first?.id
    }

    @Published var updatingTool: CommandLineTool?
    @Published var update: Updater.Release?
    @Published var hideTitles = UserDefaults.standard.bool(forKey: PanelModel.hideTitlesKey)
    @Published var autoRecord = Tracker.enabled
    @Published var launchAtLogin = false
    @Published var language = Lang.setting
    @Published var loaded = false
    @Published var now = Date()
    /// Draws without a scroll view, for --render-panel.
    var isSnapshot = false

    var handle: (PanelAction) -> Void = { _ in }

    private var scanning = false
    private var rescan = false
    private let queue = DispatchQueue(label: "ReTerm.scan", qos: .userInitiated)

    /// Reloads the history now and rescans the sessions in the background (ps and transcripts take ~100 ms).
    func reload() {
        history = History.loadFillingTopics()
        pins = Pins.load()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        now = Date()
        guard !scanning else {
            rescan = true
            return
        }
        scanning = true
        let includeTitles = !hideTitles
        queue.async { [weak self] in
            let live = scanLiveSessions(includeTitles: includeTitles)
            let tabs = detectTerminalTabs(includeTopics: false, codexSessions: false)
            DispatchQueue.main.async {
                guard let self else { return }
                self.live = live
                self.openTabs = tabs.count
                self.toolTabs = tabs.filter { $0.kind == "codex" || $0.kind == "agy" }
                self.loaded = true
                self.scanning = false
                if self.rescan {
                    self.rescan = false
                    self.reload()
                }
            }
        }
    }

    /// Shown open: everything from today (finished, closed by hand, saved), or failing that the newest group.
    var recent: [Snapshot] {
        let today = history.filter { Calendar.current.isDate($0.date, inSameDayAs: now) }
        return today.isEmpty ? Array(history.prefix(1)) : today
    }

    /// Folded away under "Earlier".
    var earlier: [Snapshot] {
        let shown = Set(recent.map(\.id))
        return history.filter { !shown.contains($0.id) }
    }

    /// A title, or its folder's name while titles are hidden.
    func shown(_ title: String, cwd: String) -> String {
        displayTitle(title, cwd: cwd, hidden: hideTitles)
    }

    /// Only a Terminal session can be closed and later resumed with `claude --resume`.
    func isFinishable(_ session: LiveSession) -> Bool {
        guard session.hostKind == .terminal, case .terminal(let app, _) = session.jump else { return false }
        return app == "Terminal"
    }

    func heading(_ snapshot: Snapshot) -> String {
        let n = snapshot.entries.count
        if snapshot.finished == true || snapshot.auto == true {
            let finished = snapshot.finished == true
            if Calendar.current.isDateInToday(snapshot.date) {
                return finished ? L("Finished today (\(n))", "今天完成（\(n)）") : L("Closed today (\(n))", "今天关闭（\(n)）")
            }
            let f = DateFormatter()
            f.locale = Lang.locale
            f.dateStyle = .medium
            f.timeStyle = .none
            let day = f.string(from: snapshot.date)
            return finished ? L("Finished \(day) (\(n))", "\(day) 完成（\(n)）") : L("Closed \(day) (\(n))", "\(day) 关闭（\(n)）")
        }
        let relative = RelativeDateTimeFormatter()
        relative.locale = Lang.locale
        let when = relative.localizedString(for: snapshot.date, relativeTo: now)
        if snapshot.closed { return L("Closed \(when) (\(n))", "\(when)关闭（\(n)）") }
        return L("Saved \(when) (\(n))", "\(when)保存（\(n)）")
    }
}

// MARK: - Panel

struct PanelView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.isSnapshot {
                content
            } else {
                FittingScroll(maxHeight: 480) { content }
            }
            if model.openTabs > 0 && !model.tryingExample {
                Divider()
                footer
            }
        }
        .frame(width: 400)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let logo = Bundle.main.image(forResource: "AppIcon") {
                Image(nsImage: logo).resizable().frame(width: 23, height: 23)
            } else {
                Image(systemName: "arrow.uturn.backward.square").foregroundColor(.accentColor)
            }
            Text("ReTerm").font(.headline)
            Spacer()
            if let tool = model.updatingTool {
                Text(L("Checking \(tool.name)…", "正在处理 \(tool.name)…")).font(.caption)
            } else if let update = model.update {
                Button(L("Update to \(update.version)", "更新到 \(update.version)")) { model.handle(.installUpdate) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            if model.isSnapshot {
                // ImageRenderer cannot draw AppKit-backed controls such as Menu.
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                Image(systemName: "gearshape").foregroundColor(.secondary)
            } else {
                Button { model.handle(.manage) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .help(L("Search and manage everything ReTerm remembers", "搜索和管理 ReTerm 记住的所有内容"))
                settingsMenu
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var settingsMenu: some View {
        Menu {
            Button(L("AI Usage & Menu Bar…", "AI 用量与菜单栏…")) { model.handle(.manageUsage) }
            Button(L("Try the Example", "试用示例")) {
                model.demoRestored = false
                model.tryingExample = true
            }
            if model.lastClosedID != nil {
                Button(L("Reopen Last Closed", "恢复最近关闭的会话") + (model.shortcutActive ? "    " + HotKey.display : "")) {
                    model.handle(.reopenLast)
                }
            }
            Divider()
            Toggle(L("Remember Sessions I Close Myself", "自动记住我自己关掉的会话"),
                   isOn: Binding(get: { model.autoRecord }, set: { _ in model.handle(.toggleAutoRecord) }))
            Toggle(L("Hide Titles & Paths", "隐藏会话标题和路径"),
                   isOn: Binding(get: { model.hideTitles }, set: { _ in model.handle(.toggleHideTitles) }))
            Toggle(L("Launch at Login", "登录时启动"),
                   isOn: Binding(get: { model.launchAtLogin }, set: { _ in model.handle(.toggleLaunchAtLogin) }))
            Picker(L("Language", "语言"),
                   selection: Binding(get: { model.language }, set: { model.handle(.setLanguage($0)) })) {
                Text(L("Same as System", "跟随系统")).tag(AppLanguage.system)
                Text("English").tag(AppLanguage.english)
                Text("中文").tag(AppLanguage.chinese)
            }
            Divider()
            Menu(L("Update CLI Tools", "更新命令行工具")) {
                ForEach(CommandLineTool.allCases, id: \.self) { tool in
                    Button(tool.name + "…") { model.handle(.updateTool(tool)) }
                }
            }.disabled(model.updatingTool != nil)
            if !model.history.isEmpty {
                Button(L("Clear History…", "清空历史…")) { model.handle(.clearHistory) }
            }
            Button(L("Check for ReTerm Updates…", "检查 ReTerm 更新…")) { model.handle(.checkForUpdates) }
            Text("ReTerm \(Updater.currentVersion)")
            Button(L("Quit ReTerm", "退出 ReTerm")) { model.handle(.quit) }
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("Settings", "设置"))
    }

    private var content: some View {
        PanelContent(model: model, usage: model.usage)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(L("\(model.openTabs) Terminal tab\(model.openTabs == 1 ? "" : "s")",
                   "\(model.openTabs) 个 Terminal 标签页"))
                .foregroundColor(.secondary)
            Spacer(minLength: 2)
            Button(model.snapshotSaved ? L("Saved ✓", "已保存 ✓") : L("Save Snapshot", "保存快照")) { model.handle(.saveOnly) }
                .buttonStyle(.plain).foregroundColor(.accentColor)
                .disabled(model.snapshotSaved)
                .help(L("Save without closing any tabs", "只记录当前标签页，不会中断任务"))
            ActionChip(title: L("Save & Close…", "保存并关闭…")) { model.handle(.saveAndClose) }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct PanelContent: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var usage: UsageMonitor
    var empty: Bool { model.live.isEmpty && model.toolTabs.isEmpty && model.history.isEmpty && model.pins.isEmpty }

    var body: some View {
        let waiting = model.live.filter { $0.status == .waiting }
        let other = model.live.filter { $0.status != .waiting }
        VStack(alignment: .leading, spacing: 4) {
            if model.tryingExample {
                example
            } else if !model.loaded {
                Muted(text: L("Looking for sessions…", "正在查找会话…"))
            } else if empty && model.openTabs == 0 && usage.enabled.isEmpty && !model.dismissedWelcome {
                welcome
            } else {
                if !waiting.isEmpty {
                    SectionTitle(text: L("Claude Code · Needs attention", "Claude Code · 待处理"))
                    ForEach(waiting, id: \.sessionId) { LiveRow(session: $0, model: model) }
                }
                if !model.history.isEmpty {
                    if !waiting.isEmpty { rule }
                    recent
                }
                if !model.pins.isEmpty {
                    if !model.history.isEmpty || !waiting.isEmpty { rule }
                    SectionTitle(text: L("Pinned", "已置顶"))
                    ForEach(model.pins, id: \.id) { HistoryRow(entry: $0, snapshot: nil, model: model) }
                }
                if !other.isEmpty || !model.toolTabs.isEmpty {
                    if !model.history.isEmpty || !waiting.isEmpty || !model.pins.isEmpty { rule }
                    SectionTitle(text: L("Open sessions", "正在运行"))
                    ForEach(other, id: \.sessionId) { LiveRow(session: $0, model: model) }
                    ForEach(model.toolTabs, id: \.tty) { tab in
                        HStack(spacing: 10) {
                            Tile(symbol: tab.symbol, tint: .blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tab.kind == "agy" ? "Antigravity" : "Codex").fontWeight(.medium)
                                Text(model.hideTitles ? "Terminal" : tab.shortPath + " · " + tab.tty)
                                    .font(.caption).lineLimit(1).truncationMode(.middle).foregroundColor(.secondary)
                            }
                            Spacer()
                            ActionChip(title: L("Go to", "前往")) { model.handle(.focusTab(tab.tty)) }
                        }.padding(.horizontal, 8).padding(.vertical, 5)
                    }
                }
                if !usage.displayed.isEmpty {
                    if !empty { rule }
                    UsageSection(monitor: usage, manage: { model.handle(.manageUsage) })
                } else if empty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.openTabs == 0
                             ? L("No sessions to reopen yet", "还没有可恢复的会话")
                             : L("Save your current tabs to return later.", "保存当前标签页，稍后就能从这里找回。"))
                            .font(.headline)
                        HStack {
                            ActionChip(title: L("Try Example", "试用示例")) { startDemo() }
                            ActionChip(title: L("AI Usage & Menu Bar", "AI 用量与菜单栏")) { model.handle(.manageUsage) }
                        }
                    }.padding(10)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rule: some View { Divider().padding(.horizontal, 8).padding(.vertical, 5) }

    private var recent: some View {
        let group = model.recent
        let more = group.count > 1 || (group.first?.entries.count ?? 0) > 3 || !model.earlier.isEmpty
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(model.showRecent ? group : Array(group.prefix(1)), id: \.id) { snapshot in
                SnapshotSection(snapshot: snapshot, model: model, condensed: !model.showRecent)
            }
            if model.showRecent {
                ForEach(model.earlier, id: \.id) { snapshot in
                    SnapshotSection(snapshot: snapshot, model: model, condensed: false)
                }
            }
            if more {
                Button { model.showRecent.toggle() } label: {
                    Label(model.showRecent ? L("Show Less", "收起历史") : L("More History", "更多历史"),
                          systemImage: model.showRecent ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.medium)).foregroundColor(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                }.buttonStyle(.plain)
            }
        }
    }

    private func startDemo() {
        model.demoRestored = false
        model.tryingExample = true
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(L("Pick up where you left off", "把刚关掉的终端找回来"))
                .font(.system(size: 18, weight: .semibold))
            Text(L("ReTerm can remember Claude Code sessions you close in Apple’s Terminal. Save Codex, Antigravity and shell tabs to reopen them in their folders.",
                   "ReTerm 可以记住你在 Mac 自带的 Terminal 里关闭的 Claude Code 会话。手动保存快照，还能找回 Codex、Antigravity 和普通终端的工作目录。"))
                .foregroundColor(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 9) {
                ActionChip(title: L("Try Example", "试用示例"), primary: true) { startDemo() }
                ActionChip(title: L("Connect AI Services", "连接 AI 服务")) { model.handle(.manageUsage) }
                Button(L("Later", "稍后")) { model.dismissWelcome() }
                    .font(.callout).foregroundColor(.accentColor).buttonStyle(.plain)
            }.padding(.top, 5)
        }.padding(14)
    }

    // The tutorial is isolated. It never opens Terminal or changes saved entries.
    private var example: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Example · No real tabs will open", "示例 · 不会打开真实窗口"))
                    .font(.caption.weight(.semibold)).foregroundColor(.secondary)
                Spacer()
                Button(L("Exit Example", "退出示例")) { model.tryingExample = false }.buttonStyle(.plain)
            }
            HStack {
                Tile(symbol: "chevron.left.forwardslash.chevron.right", tint: .blue)
                VStack(alignment: .leading) {
                    Text(L("Refine homepage navigation", "调整首页导航")).fontWeight(.semibold)
                    Text(model.demoRestored ? L("Codex · Resumed", "Codex · 已恢复") : L("Codex · Closed 9 min ago", "Codex · 9 分钟前关闭"))
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if model.demoRestored {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                } else {
                    ActionChip(title: L("Resume", "恢复对话"), primary: true) { model.demoRestored = true }
                }
            }
            if model.demoRestored {
                Text(L("Back in ~/Projects/site with the previous conversation. Plain shells reopen in their folder without rerunning commands.",
                       "回到了 ~/Projects/site，可以接着上次的对话继续。普通终端只重开目录，不会重跑命令。"))
                    .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                ActionChip(title: L("Done", "完成"), primary: true) {
                    model.tryingExample = false
                    model.dismissWelcome()
                }
            }
        }.padding(10)
    }
}

private struct Tile: View {
    let symbol: String
    let tint: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundColor(tint)
            .frame(width: 30, height: 30).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct ActionChip: View {
    let title: String
    var primary = false
    let action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                .foregroundColor(primary ? .white : .primary)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(primary ? Color.blue.opacity(hover.on ? 0.82 : 1) : Color.primary.opacity(hover.on ? 0.13 : 0.07),
                            in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).onHover { hover.on = $0 }
    }
}

// MARK: - Rows

struct LiveRow: View {
    let session: LiveSession
    @ObservedObject var model: PanelModel
    @StateObject private var hover = Flag()

    private var canJump: Bool {
        if case .unavailable = session.jump { return false }
        return true
    }

    private var place: String {
        ([session.hostLabel, model.hideTitles ? nil : session.hostDetail].compactMap { $0 }.joined(separator: " ")
            + (shortAge(session.statusSince, now: model.now).map { " · " + $0 } ?? ""))
    }

    private var tip: String {
        if model.hideTitles { return session.hostLabel }
        if case .unavailable(let reason) = session.jump { return reason + "\n" + session.cwd }
        return L("Click to bring its window to the front", "点击跳到它的窗口") + "\n" + session.cwd
    }

    var body: some View {
        HStack(spacing: 10) {
            if session.status == .waiting {
                Tile(symbol: "hand.raised.fill", tint: .orange)
            } else {
                StatusDot(status: session.status).frame(width: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.shown(session.title, cwd: session.cwd)).fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                (Text(model.hideTitles && session.status == .waiting ? L("Needs attention", "待处理") : statusText(session))
                    .foregroundColor(session.status == .waiting ? .orange : .secondary)
                    + Text(" · " + (session.status == .waiting ? "" : "Claude Code · ") + place).foregroundColor(.secondary))
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            if canJump {
                ActionChip(title: L("Go to", "前往")) { model.handle(.jump(session)) }
            } else {
                Image(systemName: "questionmark.circle").foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover.on && canJump ? Color.primary.opacity(0.07) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture { if canJump { model.handle(.jump(session)) } }
        .help(tip)
        .contextMenu {
            if canJump {
                Button(L("Go to Session", "前往会话")) { model.handle(.jump(session)) }
            }
            if model.isFinishable(session) {
                Button(L("Save & Finish Session…", "保存并结束会话…")) { model.handle(.finish(session)) }
            }
        }
    }
}

struct SnapshotSection: View {
    let snapshot: Snapshot
    @ObservedObject var model: PanelModel
    let condensed: Bool

    var body: some View {
        let remaining = snapshot.entries.filter { !$0.reopened }.count
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                SectionTitle(text: model.heading(snapshot))
                Spacer()
                if model.shortcutActive && snapshot.entries.contains(where: { $0.id == model.lastClosedID }) {
                    Text(HotKey.display).font(.caption).foregroundColor(.secondary).padding(.trailing, 8)
                }
                if remaining > 1 && (!condensed || snapshot.entries.count <= 3) && !model.isSnapshot {
                    Button(L("Reopen All (\(remaining))", "全部重新打开（\(remaining)）")) {
                        model.handle(.reopenAll(snapshot: snapshot.id))
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .padding(.trailing, 8)
                }
            }
            ForEach(condensed ? Array(snapshot.entries.prefix(3)) : snapshot.entries, id: \.id) { entry in
                HistoryRow(entry: entry, snapshot: snapshot.id, model: model)
            }
        }
    }
}

struct HistoryRow: View {
    let entry: Entry
    /// The group it is listed in; nil for a pinned entry.
    let snapshot: UUID?
    @ObservedObject var model: PanelModel
    @StateObject private var hover = Flag()

    private var open: PanelAction {
        snapshot.map { .reopen(snapshot: $0, entry: entry.id) } ?? .reopenPin(entry: entry.id)
    }

    private var openHelp: String {
        switch entry.kind {
        case "claude": return L("Reopen it in Terminal with the conversation resumed", "在 Terminal 里重新打开，并恢复对话")
        case "codex": return entry.sessionId == nil ? L("Choose a conversation in Codex", "在 Codex 中选择对话") : L("Resume the Codex session", "恢复 Codex 会话")
        case "agy": return entry.sessionId == nil ? L("Start Antigravity in this folder", "在此目录新开 Antigravity 会话") : L("Request this conversation and verify it in Antigravity", "请求恢复指定对话，请在 Antigravity 中确认")
        default: return L("Open a shell in this folder", "在这个文件夹里打开一个 shell")
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Tile(symbol: snapshot == nil ? "pin.fill" : entry.symbol, tint: snapshot == nil ? .orange : .blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.shown(entry.title, cwd: entry.cwd)).fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                let source = CommandLineTool(rawValue: entry.kind)?.name ?? "Terminal"
                Text(model.hideTitles ? source : source + " · " + entry.shortPath)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if entry.reopened {
                Image(systemName: "checkmark")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .help(L("Already reopened", "已经重新打开过"))
            }
            if model.restoring.contains(entry.id) {
                Text(L("Opening…", "正在打开…")).font(.caption).foregroundColor(.secondary)
            } else {
                let label = entry.kind == "agy" && entry.sessionId == nil ? L("New Session", "新开会话")
                    : (entry.isSession && entry.sessionId != nil ? L("Resume", "恢复对话") : L("Open", "打开"))
                ActionChip(title: label,
                           primary: snapshot != nil && model.lastClosedID == entry.id) { model.handle(open) }
                    .help(openHelp)
            }
        }
        .opacity(entry.reopened ? 0.6 : 1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover.on ? Color.primary.opacity(0.07) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture { model.handle(open) }
        .help(model.hideTitles ? openHelp : entry.cwd)
    }
}

// MARK: - Pieces

struct StatusDot: View {
    let status: LiveStatus

    var body: some View {
        Group {
            switch status {
            case .fresh, .unknown:
                Circle().strokeBorder(Color.secondary, lineWidth: 1.5)
            case .waiting:
                Circle().fill(Color.orange)
            case .idle:
                Circle().fill(Color.green)
            case .busy:
                Circle().fill(Color.blue)
            case .shell:
                Circle().fill(Color.teal)
            }
        }
        .frame(width: 9, height: 9)
        .frame(width: 14)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }
}

struct Muted: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }
}

/// A scroll view as tall as its content, up to `maxHeight`, so a short panel has no empty space.
struct FittingScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content
    @StateObject private var measured = Measured()

    var body: some View {
        ScrollView(.vertical) {
            content.background(GeometryReader { proxy in
                Color.clear.preference(key: ContentHeight.self, value: proxy.size.height)
            })
        }
        .frame(height: min(measured.height, maxHeight))
        .onPreferenceChange(ContentHeight.self) { measured.height = $0 }
    }
}

/// View state kept in objects: the Command Line Tools have no plugin for SwiftUI's @State macro.
final class Flag: ObservableObject {
    @Published var on = false
}

final class Measured: ObservableObject {
    @Published var height: CGFloat = 120
}

private struct ContentHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Picture of the panel (development aid)

/// --render-panel <out.png> [--dark] [--sample]: draws the panel to a PNG, with live data or sample data.
@MainActor
func renderPanel(to path: String, dark: Bool, sample: Bool) -> Bool {
    let defaults = sample ? (UserDefaults(suiteName: "reterm.preview." + UUID().uuidString) ?? .standard) : .standard
    let model = PanelModel(usage: UsageMonitor(defaults: defaults))
    model.isSnapshot = true
    model.loaded = true
    if sample {
        model.hideTitles = false
        let flags = CommandLine.arguments
        if flags.contains("--welcome") || flags.contains("--example") {

            model.dismissedWelcome = false
            model.tryingExample = flags.contains("--example")
            model.demoRestored = flags.contains("--restored")
        } else {
            model.usage.preview(sample: true)
            let now = Date()
            model.live = [LiveSession(pid: 1, sessionId: "example", title: L("Fix the login redirect", "修复登录跳转"),
                cwd: "~/Projects/portal", status: .waiting, waitingFor: "permission prompt",
                statusSince: now.addingTimeInterval(-130), hostKind: .terminal, hostLabel: "Terminal",
                hostDetail: nil, jump: .terminal(app: "Terminal", tty: "/dev/ttys003"))]
            model.history = [Snapshot(date: now.addingTimeInterval(-550), closed: true,
                entries: [Entry(kind: "codex", cwd: "~/Projects/site", tty: "", sessionId: "example-id",
                                reopened: flags.contains("--restored"), topic: L("Refine homepage navigation", "调整首页导航"))])]
            model.openTabs = 3
        }
    } else {
        model.usage.preview(sample: false)
        model.history = History.loadFillingTopics()
        model.pins = Pins.load()
        model.live = scanLiveSessions(includeTitles: !model.hideTitles)
        model.openTabs = detectTerminalTabs(includeTopics: false, codexSessions: false).count
    }
    let view = PanelView(model: model)
        .background(dark ? Color(white: 0.17) : Color(white: 0.96))
        .environment(\.colorScheme, dark ? .dark : .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return false }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}
