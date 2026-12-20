import Foundation

enum UsageProvider: String, CaseIterable, Codable {
    case codex = "Codex", claudeCode = "Claude Code", claude = "Claude"
    case web = "Gemini Web", gemini = "Gemini", cursor = "Cursor"

    var name: String {
        switch self {
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .claude: return L("Claude Desktop", "Claude 桌面版")
        case .web: return L("Gemini Web", "Gemini 网页版")
        case .gemini: return "Antigravity"
        case .cursor: return "Cursor"
        }
    }

    var symbol: String {
        switch self {
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .claudeCode: return "terminal"
        case .claude: return "asterisk"
        case .web: return "globe"
        case .gemini: return "paperplane"
        case .cursor: return "cursorarrow"
        }
    }

    var source: String {
        switch self {
        case .codex: return "ChatGPT · Codex"
        case .cursor: return "Cursor"
        case .claudeCode: return "Claude Code"
        case .claude: return "Claude Desktop"
        case .web: return "Gemini · Web"
        case .gemini: return "Gemini · Antigravity"
        }
    }

    var dashboard: URL {
        let address: String
        switch self {
        case .codex: address = "https://chatgpt.com/codex/settings/usage"
        case .claude, .claudeCode: address = "https://claude.ai/settings/usage"
        case .web, .gemini: address = "https://gemini.google.com/usage"
        case .cursor: address = "https://cursor.com/dashboard/spending"
        }
        return URL(string: address)!
    }

    var key: String {
        switch self {
        case .web: return "GeminiWeb"
        case .claudeCode: return "ClaudeCode"
        default: return rawValue
        }
    }

    var enabled: Bool { monitored(in: .standard) }

    func monitored(in defaults: UserDefaults) -> Bool { defaults.bool(forKey: "monitor" + key) }
}

struct UsageWindow: Codable, Equatable {
    let label: String
    let remaining: Double
    let reset: Date?

    var percent: String {
        if remaining > 0 && remaining < 1 { return "<1%" }
        if remaining > 99 && remaining < 100 { return ">99%" }
        return "\(Int(remaining.rounded()))%"
    }

    var resetText: String {
        guard let reset else { return "—" }
        let f = DateFormatter()
        f.locale = Lang.locale
        f.dateFormat = Calendar.current.isDateInToday(reset) ? "HH:mm" : (Lang.isChinese ? "M/d HH:mm" : "d MMM HH:mm")
        return f.string(from: reset)
    }
}

// Stores only the non-identifying fields needed by the panel. Never persist raw provider responses.
struct UsageReading: Codable, Equatable {
    let plan: String?
    let sampled: Date
    let windows: [UsageWindow]

    func current(at now: Date) -> UsageReading? {
        guard (-60...900).contains(now.timeIntervalSince(sampled)) else { return nil }
        let valid = windows.filter { ($0.reset ?? .distantFuture) > now }
        guard !valid.isEmpty else { return nil }
        return UsageReading(plan: plan, sampled: sampled, windows: valid)
    }

    var lowest: UsageWindow? { windows.min { $0.remaining < $1.remaining } }
}

/// Status items compete with application menus for space. Never substitute a plan,
/// a loading indicator or a disconnected service for a real percentage.
struct MenuBarSelection: Equatable {
    var providers = Set<UsageProvider>()
    var showWaiting = false

    var iconOnly: Bool { providers.isEmpty && !showWaiting }

    struct Part: Equatable {
        let provider: UsageProvider? // nil is the waiting count.
        let value: String
        let identified: Bool
        var symbol: String? { identified ? provider?.symbol ?? "bell" : nil }
    }

    func parts(enabled: [UsageProvider], readings: [UsageProvider: UsageReading],
               waiting: Int, now: Date = Date()) -> [Part] {
        // Keep every symbol stable even if another pinned source drops offline.
        let identify = providers.count + (showWaiting ? 1 : 0) > 1
        var items: [Part] = []
        if showWaiting && waiting > 0 {
            items.append(Part(provider: nil, value: String(waiting), identified: identify))
        }
        for provider in enabled where providers.contains(provider) {
            if let value = readings[provider]?.current(at: now)?.lowest?.percent {
                items.append(Part(provider: provider, value: value, identified: identify))
            }
        }
        return items
    }

    static func load(from preferences: UserDefaults) -> Self {
        let ids = preferences.stringArray(forKey: "menuBarUsageProviders") ?? []
        return Self(providers: Set(ids.compactMap(UsageProvider.init(rawValue:))),
                    showWaiting: preferences.bool(forKey: "menuBarWaitingCount"))
    }

    func save(to preferences: UserDefaults) {
        preferences.set(providers.map(\.rawValue).sorted(), forKey: "menuBarUsageProviders")
        preferences.set(showWaiting, forKey: "menuBarWaitingCount")
    }
}

enum UsageParser {
    private typealias JSON = [String: Any]

    private static func object(_ data: Data) -> JSON? {
        guard data.count < 4_194_304 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? JSON
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let f = ISO8601DateFormatter()
        if let date = f.date(from: text) { return date }
        f.formatOptions.insert(.withFractionalSeconds)
        return f.date(from: text)
    }

    private static func plan(_ value: Any?) -> String? {
        guard let raw = value as? String, !raw.isEmpty, raw.count <= 16,
              raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-+ ".contains($0)) }) else { return nil }
        switch raw.lowercased() {
        case "prolite", "pro_lite": return "Pro"
        case "pro_plus": return "Pro+"
        case "unknown": return nil
        default: return raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func window(_ label: String, used: Any?, reset: Date?) -> UsageWindow? {
        guard let n = number(used), (0...100).contains(n) else { return nil }
        return UsageWindow(label: label, remaining: 100 - n, reset: reset)
    }

    static func codex(_ data: Data, now: Date = Date()) -> UsageReading? {
        guard let root = object(data) else { return nil }
        let byID = root["rateLimitsByLimitId"] as? JSON
        guard let limits = (byID?["codex"] ?? root["rateLimits"]) as? JSON,
              (limits["limitId"] as? String ?? "codex") == "codex" else { return nil }
        let windows = ["primary", "secondary"].compactMap { key -> UsageWindow? in
            guard let item = limits[key] as? JSON,
                  let minutes = number(item["windowDurationMins"]), (1...525600).contains(minutes) else { return nil }
            let m = Int(minutes)
            let name = m % 1440 == 0 ? "\(m / 1440)d" : m % 60 == 0 ? "\(m / 60)h" : "\(m)m"
            let reset = number(item["resetsAt"]).map { Date(timeIntervalSince1970: $0) }
            return window(name, used: item["usedPercent"], reset: reset)
        }
        return UsageReading(plan: plan(limits["planType"]), sampled: now, windows: windows).current(at: now)
    }

    static func gemini(_ data: Data, now: Date = Date()) -> UsageReading? {
        guard let root = object(data), root["status"] as? String == "SUCCESS",
              let command = root["command"] as? JSON, command["name"] as? String == "usage",
              let data = command["data"] as? JSON, let groups = data["groups"] as? [JSON] else { return nil }
        let buckets = groups.flatMap { $0["buckets"] as? [JSON] ?? [] }
        // The same response contains third-party models. Those are not a Claude account.
        let windows = [("gemini-5h", "5h"), ("gemini-weekly", "7d")].compactMap { id, name -> UsageWindow? in
            guard let bucket = buckets.first(where: { $0["id"] as? String == id }),
                  let fraction = number(bucket["remaining_fraction"]), (0...1).contains(fraction) else { return nil }
            let reset = date(bucket["reset_time"]).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
            return UsageWindow(label: name, remaining: fraction * 100, reset: reset)
        }
        return UsageReading(plan: nil, sampled: now, windows: windows).current(at: now)
    }

    static func claude(_ data: Data, now: Date = Date()) -> UsageReading? {
        guard let root = object(data), let version = number(root["version"]), [1, 2].contains(version),
              let sample = (root["samples"] as? [JSON])?.last, let t = number(sample["t"]),
              let usage = version == 2 ? sample["u"] as? JSON : sample else { return nil }
        // An empty last sample may be a switch to a Free account. Never reuse an earlier plan.
        let windows = [window("5h", used: usage["fh"], reset: nil),
                       window("7d", used: usage["sd"], reset: nil)].compactMap { $0 }
        return UsageReading(plan: nil, sampled: Date(timeIntervalSince1970: t / 1000), windows: windows).current(at: now)
    }

    static func cursor(_ data: Data, now: Date = Date()) -> UsageReading? {
        guard let root = object(data), root["isUnlimited"] as? Bool != true,
              let usage = root["individualUsage"] as? JSON,
              let pool = usage["plan"] as? JSON, pool["enabled"] as? Bool != false else { return nil }
        let reset = date(root["billingCycleEnd"])
        var windows = [window("Auto", used: pool["autoPercentUsed"], reset: reset),
                       window("API", used: pool["apiPercentUsed"], reset: reset)].compactMap { $0 }
        if windows.isEmpty, let total = window("Total", used: pool["totalPercentUsed"], reset: reset) { windows = [total] }
        return UsageReading(plan: plan(root["membershipType"]), sampled: now, windows: windows).current(at: now)
    }
}
