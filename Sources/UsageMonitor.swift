import AppKit

/// Owns the menu's quota snapshots. Only the selected providers are polled.
final class UsageMonitor: ObservableObject {
    @Published private(set) var enabled: [UsageProvider]
    @Published private(set) var hidden: Set<UsageProvider>
    @Published private(set) var readings: [UsageProvider: UsageReading] = [:]
    @Published private(set) var busy: Set<UsageProvider> = []
    @Published private(set) var lastSuccess: [UsageProvider: Date] = [:]
    @Published private(set) var claudeSeconds = 0
    @Published private(set) var codeConnected = false
    @Published private(set) var codePlan: String?
    @Published private(set) var labels: [UsageProvider: String] = [:]
    @Published var selection: MenuBarSelection {
        didSet { if !isSample { selection.save(to: defaults); changed() } }
    }
    private let defaults: UserDefaults
    private(set) var isSample = false
    private var hasClaude: Bool {
        isSample || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
    }
    private var badgeParts: [MenuBarSelection.Part]?
    private var expired = Set<UsageProvider>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Existing monitors were visible in 0.6. Preserve their settings and pins.
        enabled = UsageProvider.allCases.filter { $0.monitored(in: defaults) }
        hidden = Set(UsageProvider.allCases.filter { defaults.bool(forKey: "panelHidden" + $0.key) })
        selection = MenuBarSelection.load(from: defaults)
        for p in UsageProvider.allCases {
            labels[p] = defaults.string(forKey: "plan" + p.key)
            lastSuccess[p] = defaults.object(forKey: "lastQuota" + p.key) as? Date
        }
    }

    var displayed: [UsageProvider] { enabled.filter { !hidden.contains($0) } }
    var showActivity: Bool { displayed.contains(.claude) && hasClaude && current(.claude) == nil }

    func setVisible(_ p: UsageProvider, _ visible: Bool) {
        if visible { hidden.remove(p) } else { hidden.insert(p) }
        if !isSample { defaults.set(!visible, forKey: "panelHidden" + p.key); changed() }
    }

    func current(_ p: UsageProvider) -> UsageReading? {
        isSample ? readings[p] : readings[p]?.current(at: Date())
    }

    enum Status { case off, loading, disconnected, expired, failed, noData, ready }

    func status(_ p: UsageProvider, now: Date = Date()) -> Status {
        guard enabled.contains(p) else { return .off }
        if isSample { return readings[p] == nil ? .noData : .ready }
        if readings[p]?.current(at: now) != nil { return .ready }
        if busy.contains(p) { return .loading }
        if p == .cursor && !CursorUsage.shared.connected { return .disconnected }
        if p == .claudeCode && !codeConnected { return .disconnected }
        if expired.contains(p) || readings[p] != nil ||
            lastSuccess[p].map({ now.timeIntervalSince($0) > 900 }) == true { return .expired }
        return lastSuccess[p] != nil || p == .codex || p == .gemini || p == .cursor ? .failed : .noData
    }

    func message(_ p: UsageProvider) -> String {
        switch status(p) {
        case .off: return L("Off", "未启用")
        case .loading: return L("Checking…", "查询中…")
        case .expired: return L("Reading expired", "读数已过期")
        case .disconnected:
            return p == .claudeCode ? L("Status line not connected", "尚未连接本机状态行") : L("Not connected", "未连接")
        case .failed: return L("Refresh failed", "刷新失败")
        case .ready: return L("Available", "可用")
        case .noData:
            return p == .claudeCode ? L("No status line quota yet", "状态行暂无额度数据") : L("No quota data", "暂无额度数据")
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
        guard !isSample, timer == nil else { return }
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke),
                                                         name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func woke() {
        previousActive = nil
        tick()
    }

    private func tick() {
        guard !isSample else { return }
        let now = Date()
        let current = readings.compactMapValues { $0.current(at: now) }
        if current != readings {
            for p in readings.keys where current[p] == nil { expired.insert(p) }
            readings = current
            nextCheck = .distantPast
            changed()
        }
        if enabled.contains(.claude) { trackClaude(now: now) }
        if enabled.contains(.claudeCode), !busy.contains(.claudeCode) {
            let recent = codeConnected ? ClaudeCodeUsage.read()?.current(at: now) : nil
            if readings[.claudeCode] != recent { record(.claudeCode, recent) }
        }
        if enabled.contains(.web), !busy.contains(.web) {
            let recent = GeminiWeb.read(now: now)
            if readings[.web] != recent { record(.web, recent) }
        }
        if now >= nextCheck { refresh() }
    }

    func setEnabled(_ provider: UsageProvider, _ on: Bool) {
        guard !isSample, enabled.contains(provider) != on else { return }
        defaults.set(on, forKey: "monitor" + provider.key)
        enabled = UsageProvider.allCases.filter { $0.monitored(in: defaults) }
        if on {
            if nextCheck == .distantFuture { nextCheck = Date().addingTimeInterval(300) }
            if provider == .claude { trackClaude(now: Date()) }
            refresh(provider)
        } else {
            pending[provider] = nil
            busy.remove(provider)
            readings[provider] = nil
            if provider == .claudeCode { codePlan = nil }
            if provider == .claude { saveActivity(); previousActive = nil }
            if provider == .cursor && !CursorUsage.shared.connected { CursorUsage.shared.cancelSignIn() }
        }
        changed()
    }

    func setLabel(_ label: String?, for provider: UsageProvider) {
        labels[provider] = label
        guard !isSample else { return }
        defaults.set(label, forKey: "plan" + provider.key)
        changed()
    }

    func label(_ provider: UsageProvider) -> String? {
        let reading = current(provider)
        if provider == .cursor && reading == nil { return nil }
        if provider == .claudeCode { return labels[provider] ?? codePlan ?? reading?.plan }
        return labels[provider] ?? reading?.plan
    }

    func checkCodeConnection() {
        guard !isSample else { return }
        codeConnected = ClaudeCodeUsage.connected
        if !codeConnected && readings[.claudeCode] != nil { record(.claudeCode, nil) }
    }

    func configureClaudeCode() {
        guard !isSample else { return }
        ClaudeCodeUsage.configure()
        checkCodeConnection()
        refresh(.claudeCode)
    }

    func refresh() {
        guard !isSample, !enabled.isEmpty else { nextCheck = .distantFuture; return }
        nextCheck = Date().addingTimeInterval(300)
        for provider in enabled { refresh(provider) }
    }

    func refresh(_ provider: UsageProvider) {
        guard !isSample, enabled.contains(provider), !busy.contains(provider) else { return }
        if provider == .cursor && !CursorUsage.shared.connected { return }
        let id = begin(provider)
        if provider == .cursor {
            CursorUsage.shared.refresh { [weak self] data in
                self?.finish(provider, id, data.flatMap { UsageParser.cursor($0) })
            }
        } else {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                // An authenticated CLI may report a plan before its status line reports a quota.
                let plan = provider == .claudeCode ? ClaudeCodeUsage.plan() : nil
                let connected = provider != .claudeCode || ClaudeCodeUsage.connected
                let reading = connected ? UsageParser.read(provider)?.current(at: Date()) : nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.pending[provider] == id else { return }
                    if provider == .claudeCode {
                        self.codePlan = plan
                        self.codeConnected = connected
                    }
                    self.finish(provider, id, reading)
                }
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
        record(provider, reading)
    }

    private func record(_ provider: UsageProvider, _ reading: UsageReading?) {
        if let reading {
            expired.remove(provider)
            lastSuccess[provider] = reading.sampled
            // --usage is read-only. Only the running menu bar app remembers timestamps.
            if timer != nil { defaults.set(reading.sampled, forKey: "lastQuota" + provider.key) }
        }
        readings[provider] = reading
        changed()
    }

    func connectCursor() {
        guard !isSample, !busy.contains(.cursor) else { return }
        let newlyEnabled = !enabled.contains(.cursor)
        if newlyEnabled {
            defaults.set(true, forKey: "monitor" + UsageProvider.cursor.key)
            enabled = UsageProvider.allCases.filter { $0.monitored(in: defaults) }
        }
        let id = begin(.cursor)
        CursorUsage.shared.connect { [weak self] data in
            guard let self, self.pending[.cursor] == id else { return }
            if newlyEnabled && data == nil && !CursorUsage.shared.connected {
                self.setEnabled(.cursor, false)
            } else {
                self.finish(.cursor, id, data.flatMap { UsageParser.cursor($0) })
            }
        }
    }

    func disconnectCursor() {
        guard !isSample else { return }
        setEnabled(.cursor, false)
        CursorUsage.shared.disconnect()
        defaults.removeObject(forKey: "lastQuota" + UsageProvider.cursor.key)
        lastSuccess[.cursor] = nil
        expired.remove(.cursor)
        changed()
    }

    // No input events, window titles or browser activity are collected. Count only consecutive
    // foreground samples, dropping idle time and gaps after sleep or a suspended process.
    private func trackClaude(now: Date) {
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
        guard !isSample, lastSaved != claudeSeconds else { return }
        defaults.set(["day": today, "seconds": claudeSeconds], forKey: "claudeForeground")
        lastSaved = claudeSeconds
    }

    var duration: String {
        let minutes = claudeSeconds / 60
        if claudeSeconds > 0 && minutes == 0 { return "<1m" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    func applyBadge(waiting: Int, to item: NSStatusItem) {
        guard !isSample, let button = item.button else { return }
        let parts = selection.parts(enabled: enabled, readings: readings, waiting: waiting)
        guard parts != badgeParts else { return }
        badgeParts = parts
        let result = NSMutableAttributedString()
        func append(_ text: String) {
            result.append(NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            ]))
        }
        for part in parts {
            if result.length > 0 { append("  ") }
            if let symbol = part.symbol {
                if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: part.provider?.name ?? L("Waiting", "待处理")) {
                    image.isTemplate = true
                    let attachment = NSTextAttachment()
                    attachment.image = image
                    attachment.bounds = NSRect(x: 0, y: -2, width: 14, height: 13)
                    result.append(NSAttributedString(attachment: attachment))
                    append(" ")
                } else {
                    append((part.provider?.name ?? L("Waiting", "待处理")) + " ")
                }
            }
            append(part.value)
        }
        button.attributedTitle = result
        button.imagePosition = parts.isEmpty ? .imageOnly : .imageLeft
        item.length = parts.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
    }

    var toolTip: String {
        let visible = enabled.filter { !hidden.contains($0) || selection.providers.contains($0) }
        guard !visible.isEmpty else { return "" }
        var lines = [L("AI usage · remaining", "AI 用量 · 剩余额度")]
        for p in visible {
            let name = p.source + (label(p).map { " (\($0))" } ?? "")
            let detail = current(p)?.windows.map { w in
                "\(w.label) \(w.percent)" + (w.reset == nil ? "" : " ↻ \(w.resetText)")
            }.joined(separator: "  ") ?? message(p)
            lines.append("\(name)   \(detail)")
        }
        return lines.joined(separator: "\n")
    }

    /// Used only by --render-panel. The --sample variant is fully offline.
    func preview(sample: Bool) {
        isSample = sample
        if sample {
            enabled = [.codex, .web, .gemini, .claude]
            selection = MenuBarSelection()
            labels = [.claude: "Free"]
            codePlan = nil
            codeConnected = false
            hidden = []
            readings = [:]
            lastSuccess = [:]
        }
        let now = Date()
        let short = now.addingTimeInterval(5400), week = now.addingTimeInterval(302400)
        for p in enabled {
            if sample {
                switch p {
                case .claude: claudeSeconds = 1320
                case .cursor, .claudeCode: break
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
        lastSuccess = readings.mapValues(\.sampled)
    }
}

extension UsageParser {
    static func read(_ provider: UsageProvider) -> UsageReading? {
        switch provider {
        case .web: return GeminiWeb.read()
        case .cursor: return nil // Cursor's interactive WebKit session runs on the main thread.
        case .codex: return UsageCLI.codex().flatMap { codex($0) }
        case .gemini: return UsageCLI.gemini().flatMap { gemini($0) }
        case .claudeCode: return ClaudeCodeUsage.read()
        case .claude:
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            return claude(data)
        }
    }
}
