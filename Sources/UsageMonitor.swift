import AppKit

/// Owns the menu's quota snapshots. Only the selected providers are polled.
final class UsageMonitor: ObservableObject {
    @Published private(set) var enabled = UsageProvider.allCases.filter { $0.enabled }
    @Published private(set) var readings: [UsageProvider: UsageReading] = [:]
    @Published private(set) var busy: Set<UsageProvider> = []
    @Published private(set) var lastCheck: Date?
    @Published private(set) var claudeSeconds = 0
    @Published var selection = MenuBarSelection.load(from: .standard) {
        didSet { selection.save(to: .standard); changed() }
    }

    // Keep setup prompts in Settings. Only show a provider here if there is a
    // reading or an installed Claude Desktop for local activity tracking.
    private let hasClaude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
    private var isSample = false
    var displayed: [UsageProvider] {
        enabled.filter { p in
            (p == .claude && (hasClaude || isSample)) || readings[p]?.current(at: Date()) != nil
        }
    }

    func setPinned(_ p: UsageProvider, _ pinned: Bool) {
        if pinned { selection.providers.insert(p) } else { selection.providers.remove(p) }
    }

    var changed: () -> Void = {}
    private var timer: Timer?
    private var nextCheck = Date.distantPast
    private var pending: [UsageProvider: UUID] = [:]
    private var previousActive: Date?
    private var today = Date.distantPast
    private var lastSaved = 0

    func start() {
        tick()
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke),
                                                         name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func woke() {
        previousActive = nil
        tick()
    }

    private func tick() {
        let now = Date()
        let current = readings.compactMapValues { $0.current(at: now) }
        if current != readings {
            readings = current
            nextCheck = .distantPast
            changed()
        }
        if enabled.contains(.claude) { trackClaude(now: now) }
        if enabled.contains(.web), !busy.contains(.web) {
            let recent = GeminiWeb.read(now: now)
            if readings[.web] != recent { readings[.web] = recent; changed() }
        }
        if now >= nextCheck { refresh() }
    }

    func setEnabled(_ provider: UsageProvider, _ on: Bool) {
        provider.enabled = on
        enabled = UsageProvider.allCases.filter { $0.enabled }
        if on {
            if nextCheck == .distantFuture { nextCheck = Date().addingTimeInterval(300) }
            if provider == .claude { trackClaude(now: Date()) }
            refresh(provider)
        } else {
            setPinned(provider, false)
            pending[provider] = nil
            busy.remove(provider)
            readings[provider] = nil
            if provider == .claude { saveActivity(); previousActive = nil }
        }
        changed()
    }

    func setLabel(_ label: String?, for provider: UsageProvider) {
        provider.label = label
        objectWillChange.send()
        changed()
    }

    func label(_ provider: UsageProvider) -> String? {
        if isSample { return readings[provider]?.plan ?? (provider == .claude ? "Free" : nil) }
        return provider.label ?? readings[provider]?.plan
    }

    func refresh() {
        guard !enabled.isEmpty else { nextCheck = .distantFuture; return }
        nextCheck = Date().addingTimeInterval(300)
        for provider in enabled { refresh(provider) }
    }

    private func refresh(_ provider: UsageProvider) {
        guard !busy.contains(provider) else { return }
        if provider == .cursor && !CursorUsage.shared.connected { return }
        let id = begin(provider)
        if provider == .cursor {
            CursorUsage.shared.refresh { [weak self] data in
                self?.finish(provider, id, data.flatMap { UsageParser.cursor($0) })
            }
        } else {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let reading = UsageParser.read(provider)
                DispatchQueue.main.async { [weak self] in self?.finish(provider, id, reading) }
            }
        }
    }

    private func begin(_ provider: UsageProvider) -> UUID {
        let id = UUID()
        pending[provider] = id
        busy.insert(provider)
        return id
    }

    private func finish(_ provider: UsageProvider, _ id: UUID, _ reading: UsageReading?) {
        guard pending[provider] == id, enabled.contains(provider) else { return }
        pending[provider] = nil
        busy.remove(provider)
        readings[provider] = reading
        lastCheck = Date()
        changed()
    }

    func connectCursor() {
        if !enabled.contains(.cursor) { setEnabled(.cursor, true) }
        let id = begin(.cursor)
        CursorUsage.shared.connect { [weak self] data in
            self?.finish(.cursor, id, data.flatMap { UsageParser.cursor($0) })
        }
    }

    func disconnectCursor() {
        CursorUsage.shared.disconnect()
        readings[.cursor] = nil
        setPinned(.cursor, false)
        changed()
    }

    // No input events, window titles or browser activity are collected. Count only consecutive
    // foreground samples, dropping idle time and gaps after sleep or a suspended process.
    private func trackClaude(now: Date) {
        let defaults = UserDefaults.standard
        let day = Calendar.current.startOfDay(for: now)
        if today != day {
            today = day
            previousActive = nil
            let saved = defaults.dictionary(forKey: "claudeForeground")
            claudeSeconds = (saved?["day"] as? Date) == day ? (saved?["seconds"] as? Int ?? 0) : 0
            lastSaved = claudeSeconds
        }
        guard let anyEvent = CGEventType(rawValue: UInt32.max),
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.anthropic.claudefordesktop",
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent) < 120 else {
            previousActive = nil
            saveActivity()
            return
        }
        defer { previousActive = now }
        guard let start = previousActive, (0...20).contains(now.timeIntervalSince(start)) else { return }
        claudeSeconds += Int(now.timeIntervalSince(start).rounded())
        if claudeSeconds - lastSaved >= 60 { saveActivity() }
        changed()
    }

    func saveActivity() {
        guard lastSaved != claudeSeconds else { return }
        UserDefaults.standard.set(["day": today, "seconds": claudeSeconds], forKey: "claudeForeground")
        lastSaved = claudeSeconds
    }

    var duration: String {
        let minutes = claudeSeconds / 60
        if claudeSeconds > 0 && minutes == 0 { return "<1m" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    func badge(waiting: Int) -> String {
        selection.title(enabled: enabled, readings: readings, waiting: waiting)
    }

    func fallback(_ p: UsageProvider) -> String {
        if busy.contains(p) { return L("Checking…", "正在查询…") }
        switch p {
        case .cursor:
            return CursorUsage.shared.connected ? L("Reconnect Cursor", "重新连接 Cursor") : L("Connect Cursor", "连接 Cursor")
        case .claude:
            return L("Today · \(duration) active", "今日前台使用 \(duration)")
        case .codex: return L("Check Codex sign-in", "请检查 Codex 登录状态")
        case .web: return L("Connect Chrome…", "连接 Chrome…")
        case .gemini: return L("Check Antigravity sign-in", "请检查 Antigravity 登录状态")
        }
    }

    var toolTip: String {
        let visible = displayed
        guard !visible.isEmpty else { return "" }
        var lines = [L("AI usage · remaining", "AI 用量 · 剩余额度")]
        for p in visible {
            let name = p.source + (label(p).map { " (\($0))" } ?? "")
            let detail = readings[p]?.current(at: Date())?.windows.map { w in
                "\(w.label) \(w.percent)" + (w.reset == nil ? "" : " ↻ \(w.resetText)")
            }.joined(separator: "  ") ?? fallback(p)
            lines.append("\(name)   \(detail)")
        }
        return lines.joined(separator: "\n")
    }

    /// Used only by --render-panel. The --sample variant is fully offline.
    func preview(sample: Bool) {
        isSample = sample
        if sample { enabled = [.codex, .claude, .web, .gemini] }
        let now = Date()
        let short = now.addingTimeInterval(5400), week = now.addingTimeInterval(302400)
        for p in enabled {
            if sample {
                switch p {
                case .claude: claudeSeconds = 1320
                case .cursor: break
                case .codex: readings[p] = UsageReading(plan: "Pro", sampled: now, windows: [
                    UsageWindow(label: "7d", remaining: 63, reset: week)])
                case .web: readings[p] = UsageReading(plan: "Pro", sampled: now, windows: [
                    UsageWindow(label: "5h", remaining: 100, reset: short),
                    UsageWindow(label: "7d", remaining: 99, reset: week)])
                case .gemini: readings[p] = UsageReading(plan: "Pro", sampled: now, windows: [
                    UsageWindow(label: "5h", remaining: 100, reset: short),
                    UsageWindow(label: "7d", remaining: 86, reset: week)])
                }
            } else if p != .cursor {
                readings[p] = UsageParser.read(p)
            }
        }
        lastCheck = now
    }
}
