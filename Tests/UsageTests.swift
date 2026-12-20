import Foundation

// Offline fixtures. Compile with the ReTerm sources except main.swift.
@main
enum UsageTests {
    static let now = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01 00:00 UTC
    static func json(_ text: String) -> Data { Data(text.utf8) }

    static func main() {
        codex()
        gemini()
        claude()
        cursor()
        geminiWeb()
        menuBar()
        monitorPreferences()
        independentClaudeSources()
        claudeStatusLine()
        for parse in [UsageParser.codex, UsageParser.gemini, UsageParser.claude, UsageParser.cursor] {
            for invalid in ["{", "null", "[]", "{}"] {
                precondition(parse(json(invalid), now) == nil)
            }
        }
        for (left, text) in [(0.0, "0%"), (0.1, "<1%"), (48.6, "49%"), (99.9, ">99%"), (100.0, "100%")] {
            precondition(UsageWindow(label: "5h", remaining: left, reset: nil).percent == text)
        }
        print("Usage parser tests passed")
    }

    static func claudeStatusLine() {
        let test = json(#"{"session_id":"not-saved","rate_limits":{"five_hour":{"used_percentage":24.5,"resets_at":1704067400},"seven_day":{"used_percentage":43}}}"#)
        let result = ClaudeCodeUsage.parse(test, at: now)
        precondition(result?.windows.map(\.remaining) == [75.5, 57])
        precondition(result?.current(at: now.addingTimeInterval(201))?.windows.count == 1)
        precondition(result?.current(at: now.addingTimeInterval(901)) == nil)
        precondition(ClaudeCodeUsage.parse(json(#"{"context_window":{"used_percentage":12}}"#), at: now) == nil)
        precondition(ClaudeCodeUsage.parse(json(#"{"rate_limits":{"five_hour":{"used_percentage":101}}}"#), at: now) == nil)
        for original in ["{}", #"{"flag":true,"statusLine":{"type":"command","command":"cat | (sed -n '1p')","refreshInterval":2}}"#] {
            let exe = "/tmp/a 'quoted' application"
            let wrapped = try! ClaudeCodeUsage.updated(json(original), executable: exe, disconnect: false)
            let plain = try! ClaudeCodeUsage.updated(wrapped, executable: exe, disconnect: true)
            let before = try! JSONSerialization.jsonObject(with: json(original)) as! NSDictionary
            let after = try! JSONSerialization.jsonObject(with: plain) as! NSDictionary
            precondition(before == after)
            precondition((try? ClaudeCodeUsage.updated(wrapped, executable: exe, disconnect: false)) == nil)
        }
    }

    static func menuBar() {
        let key = "ReTerm.MenuTest." + UUID().uuidString
        let prefs = UserDefaults(suiteName: key)!
        defer { prefs.removePersistentDomain(forName: key) }
        prefs.set(true, forKey: "usageInMenuBar") // the old all-provider switch must not opt anyone in
        var selection = MenuBarSelection.load(from: prefs)
        let readings: [UsageProvider: UsageReading] = [
            .codex: UsageReading(plan: "Pro", sampled: now, windows: [
                UsageWindow(label: "7d", remaining: 62, reset: nil)]),
            .web: UsageReading(plan: "Pro", sampled: now, windows: [
                UsageWindow(label: "5h", remaining: 100, reset: nil),
                UsageWindow(label: "7d", remaining: 99, reset: nil)])]
        func parts(_ enabled: [UsageProvider] = UsageProvider.allCases, after seconds: Double = 0) -> [MenuBarSelection.Part] {
            selection.parts(enabled: enabled, readings: readings, waiting: 2, now: now.addingTimeInterval(seconds))
        }
        precondition(selection.iconOnly && parts().isEmpty)
        selection.providers = [.cursor, .claude]
        precondition(parts().isEmpty)
        selection.providers = [.web]
        precondition(parts().first?.symbol == nil && parts().first?.value == "99%")
        selection.providers.insert(.codex)
        precondition(parts().map(\.value) == ["62%", "99%"])
        precondition(parts().compactMap(\.provider) == [.codex, .web])
        precondition(parts([.codex]).first?.symbol == UsageProvider.codex.symbol)
        precondition(parts([.web]).first?.symbol == UsageProvider.web.symbol)
        precondition(Set(UsageProvider.allCases.map(\.symbol)).count == UsageProvider.allCases.count)
        precondition(parts(after: 901).isEmpty)
        selection.showWaiting = true
        precondition(parts().map(\.value) == ["2", "62%", "99%"])
        precondition(parts().first?.symbol == "bell")
        selection.save(to: prefs)
        precondition(MenuBarSelection.load(from: prefs) == selection)
        MenuBarSelection().save(to: prefs)
        selection = MenuBarSelection.load(from: prefs)
        precondition(selection.iconOnly && parts().isEmpty)
    }

    static func monitorPreferences() {
        let key = "ReTerm.MonitorTest." + UUID().uuidString
        let prefs = UserDefaults(suiteName: key)!
        defer { prefs.removePersistentDomain(forName: key) }
        let fresh = UsageMonitor(defaults: prefs)
        precondition(fresh.enabled.isEmpty && fresh.displayed.isEmpty && fresh.selection.iconOnly)
        prefs.set(true, forKey: "monitorCodex")
        prefs.set(true, forKey: "monitorGeminiWeb")
        prefs.set("Pro", forKey: "planCodex")
        prefs.set("Pro", forKey: "planCursor")
        prefs.set(now, forKey: "lastQuotaCodex")
        prefs.set(["Codex"], forKey: "menuBarUsageProviders")
        let monitor = UsageMonitor(defaults: prefs)
        precondition(monitor.displayed == [.codex, .web] && monitor.selection.providers == [.codex])
        precondition(monitor.label(.codex) == "Pro" && monitor.label(.cursor) == nil)
        precondition(monitor.status(.web, now: now) == .noData && monitor.status(.cursor, now: now) == .off)
        precondition(monitor.status(.codex, now: now) == .failed)
        precondition(monitor.status(.codex, now: now.addingTimeInterval(901)) == .expired)
        monitor.setVisible(.codex, false)
        precondition(monitor.enabled.contains(.codex) && monitor.selection.providers == [.codex])
        monitor.setPinned(.web, true)
        let next = UsageMonitor(defaults: prefs)
        precondition(next.displayed == [.web] && next.selection.providers == [.web, .codex])
        next.setEnabled(.web, false)
        precondition(next.enabled == [.codex] && next.displayed.isEmpty)
        precondition(next.selection.providers == [.web, .codex])
        next.preview(sample: true)
        precondition(next.selection.iconOnly && next.current(.codex)?.lowest?.percent == "63%")
        next.setVisible(.codex, true)
        next.setPinned(.web, false)
        next.setLabel("Plus", for: .codex)
        next.refresh()
        next.saveActivity()
        let original = UsageMonitor(defaults: prefs)
        precondition(original.enabled == [.codex] && original.displayed.isEmpty)
        precondition(original.label(.codex) == "Pro" && original.selection.providers == [.web, .codex])
        precondition(prefs.object(forKey: "claudeForeground") == nil)
    }

    static func independentClaudeSources() {
        let key = "ReTerm.ClaudeTest." + UUID().uuidString
        let prefs = UserDefaults(suiteName: key)!
        defer { prefs.removePersistentDomain(forName: key) }
        prefs.set(true, forKey: "monitorClaude")
        prefs.set("Free", forKey: "planClaude")
        let desktop = UsageMonitor(defaults: prefs)
        precondition(desktop.enabled == [.claude] && desktop.label(.claudeCode) == nil)
        prefs.set(true, forKey: "monitorClaudeCode")
        let both = UsageMonitor(defaults: prefs)
        precondition(both.enabled == [.claudeCode, .claude])
        both.setLabel("Max", for: .claudeCode)
        both.setPinned(.claudeCode, true)
        both.setVisible(.claude, false)
        let next = UsageMonitor(defaults: prefs)
        precondition(next.displayed == [.claudeCode] && next.selection.providers == [.claudeCode])
        precondition(next.label(.claudeCode) == "Max" && next.label(.claude) == "Free")
        next.setLabel(nil, for: .claudeCode)
        precondition(next.label(.claudeCode) == nil && next.label(.claude) == "Free")
        let reading = UsageReading(plan: "Free", sampled: now, windows: [
            UsageWindow(label: "5h", remaining: 54, reset: nil)])
        let items = next.selection.parts(enabled: next.enabled, readings: [.claude: reading], waiting: 0, now: now)
        precondition(items.isEmpty)
    }

    static func codex() {
        let response = json("""
        {"rateLimitsByLimitId":{"codex":{"limitId":"codex","planType":"pro_lite",
          "primary":{"windowDurationMins":300,"usedPercent":12,"resetsAt":1704067800},
          "secondary":{"windowDurationMins":10080,"usedPercent":86,"resetsAt":1704067260}}},
         "rateLimits":{"limitId":"other","primary":{"windowDurationMins":60,"usedPercent":100}}}
        """)
        let result = UsageParser.codex(response, now: now)
        precondition(result?.plan == "Pro")
        let actual = json(#"{"rateLimits":{"planType":"prolite","primary":{"usedPercent":38,"windowDurationMins":10080}}}"#)
        precondition(UsageParser.codex(actual, now: now)?.plan == "Pro")
        precondition(result?.windows.map(\.label) == ["5h", "7d"])
        precondition(result?.lowest?.percent == "14%")
        // Drop the most constrained window exactly at reset and recompute the menu bar.
        precondition(result?.current(at: now.addingTimeInterval(60))?.lowest?.percent == "88%")
        precondition(result?.current(at: now.addingTimeInterval(600)) == nil)
        let other = json(#"{"rateLimits":{"limitId":"other","primary":{"windowDurationMins":60,"usedPercent":1}}}"#)
        precondition(UsageParser.codex(other, now: now) == nil)
        let invalid = json(#"{"rateLimits":{"primary":{"windowDurationMins":0,"usedPercent":1}}}"#)
        precondition(UsageParser.codex(invalid, now: now) == nil)
    }

    static func gemini() {
        func read(_ buckets: String) -> UsageReading? {
            let data = json("""
            {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[\(buckets)]}]}}}
            """)
            return UsageParser.gemini(data, now: now)
        }
        let result = read("""
        {"id":"other-5h","remaining_fraction":0},
        {"id":"gemini-5h","remaining_fraction":0.25,"reset_time":"2024-01-01T00:01:00.000Z"},
        {"id":"gemini-weekly","remaining_fraction":0.75,"reset_time":"2024-01-08T00:00:00Z"}
        """)
        precondition(result?.windows.map(\.percent) == ["25%", "75%"])
        precondition(result?.lowest?.reset == now.addingTimeInterval(60))
        precondition(result?.current(at: now.addingTimeInterval(60))?.lowest?.label == "7d")
        precondition(read(#"{"id":"gemini-5h","remaining_fraction":1,"reset_time":"2023-12-31T23:59:59Z"}"#) == nil)
        for value in ["-0.1", "1.01", "true", "null", #""0.5""#] {
            precondition(read(#"{"id":"gemini-5h","remaining_fraction":\#(value)}"#) == nil)
        }
    }

    static func claude() {
        let old = json(#"{"version":1,"samples":[{"t":1704067200000,"fh":42,"sd":null}]}"#)
        precondition(UsageParser.claude(old, now: now)?.lowest?.percent == "58%")
        func read(_ usage: String, offset: Double = 0) -> UsageReading? {
            let data = json("""
            {"version":2,"samples":[{"t":1704067199000,"org":"old","u":{"sd":99}},
                                    {"t":1704067200000,"org":"new","u":\(usage)}]}
            """)
            return UsageParser.claude(data, now: now.addingTimeInterval(offset))
        }
        precondition(read("{}") == nil) // A new account with no quota must not inherit the old plan.
        precondition(read(#"{"sd":101,"fh":false}"#) == nil)
        precondition(read(#"{"fh":0,"sd":30}"#)?.windows.map(\.percent) == ["100%", "70%"])
        precondition(read(#"{"fh":55}"#, offset: 901) == nil)
        precondition(read(#"{"fh":55}"#, offset: -61) == nil)
    }

    static func geminiWeb() {
        let calendar = Calendar(identifier: .gregorian)
        let stamp = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 22, minute: 40, second: 12))!
        func test(_ text: String, month: Int, day: Int, hour: Int) {
            let date = GeminiWeb.resetTime(text, from: stamp)!
            let result = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            precondition(result.year == (month == 12 ? 2026 : 2027) && result.month == month && result.day == day)
            precondition(result.hour == hour && result.minute == 16 && result.second == 0)
        }
        test("Resets at 11:16 pm", month: 12, day: 31, hour: 23)
        test("Resets at 2:16 am", month: 1, day: 1, hour: 2)
        test("Resets on 2 Jan at 7:16 pm", month: 1, day: 2, hour: 19)
        precondition(GeminiWeb.resetTime("unknown", from: stamp) == nil)
        let item = GeminiWeb.Report.Item(label: "5h", used: 3, reset: nil)
        precondition(GeminiWeb.Report(type: "gemini-web", windows: [item]).reading(at: stamp)?.lowest?.percent == "97%")
        precondition(GeminiWeb.Report(type: "gemini-web", windows: [item, item]).reading(at: stamp) == nil)
        precondition(GeminiWeb.Report(type: "unrelated", windows: [item]).reading(at: stamp) == nil)
    }

    static func cursor() {
        func read(_ fields: String, unlimited: Bool = false) -> UsageReading? {
            let data = json("""
            {"membershipType":"pro_plus","isUnlimited":\(unlimited),"billingCycleEnd":"2024-01-01T00:05:00Z",
             "individualUsage":{"plan":{\(fields)}}}
            """)
            return UsageParser.cursor(data, now: now)
        }
        let result = read(#""autoPercentUsed":0,"apiPercentUsed":61,"totalPercentUsed":99"#)
        precondition(result?.plan == "Pro+" && result?.windows.map(\.label) == ["Auto", "API"])
        precondition(result?.lowest?.percent == "39%")
        precondition(result?.current(at: now.addingTimeInterval(300)) == nil)
        precondition(read(#""totalPercentUsed":100"#)?.lowest?.percent == "0%")
        precondition(read(#""enabled":false,"totalPercentUsed":8"#) == nil)
        precondition(read(#""totalPercentUsed":8"#, unlimited: true) == nil)
        precondition(read(#""apiPercentUsed":-2,"autoPercentUsed":true"#) == nil)
    }
}
