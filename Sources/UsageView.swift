import SwiftUI

struct UsageSettings: View {
    @ObservedObject var monitor: UsageMonitor
    var connect: () -> Void
    var setupWeb: () -> Void

    var body: some View {
        Menu(L("AI Usage", "AI 用量")) {
            Menu(L("Menu Bar", "菜单栏")) {
                Toggle(L("Icon Only", "仅图标"), isOn: Binding(
                    get: { monitor.selection.iconOnly },
                    set: { if $0 { monitor.selection = MenuBarSelection() } }
                ))
                Divider()
                ForEach(monitor.enabled, id: \.self) { p in
                    if monitor.readings[p]?.current(at: Date()) != nil || monitor.selection.providers.contains(p) {
                        PinToggle(monitor: monitor, p: p, title: p.source)
                    }
                }
                Divider()
                Toggle(L("Waiting Session Count", "待处理会话数"), isOn: $monitor.selection.showWaiting)
            }
            Menu(L("Show in Panel", "面板显示")) {
                ForEach(UsageProvider.allCases, id: \.self) { p in
                    Toggle(p.source, isOn: Binding(get: { monitor.enabled.contains(p) },
                                                   set: { monitor.setEnabled(p, $0) }))
                }
            }
            if !monitor.enabled.isEmpty {
                Menu(L("Plan Labels", "套餐标签")) {
                    ForEach(monitor.enabled, id: \.self) { p in
                        Picker(p.source, selection: Binding(get: { p.label ?? "" }, set: {
                            monitor.setLabel($0.isEmpty ? nil : $0, for: p)
                        })) {
                            Text(L("Automatic", "自动")).tag("")
                            ForEach(["Free", "Plus", "Pro", "Pro+", "Max", "Ultra", "Team"], id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
            Divider()
            Button(L("Connect Gemini Web…", "连接 Gemini 网页版…"), action: setupWeb)
            Button(L("Connect Cursor…", "连接 Cursor…"), action: connect)
            if CursorUsage.shared.connected {
                Button(L("Disconnect Cursor", "断开 Cursor 连接")) { monitor.disconnectCursor() }
            }
        }
    }
}

private struct PinToggle: View {
    @ObservedObject var monitor: UsageMonitor
    let p: UsageProvider
    let title: String

    var body: some View {
        Toggle(title, isOn: Binding(get: { monitor.selection.providers.contains(p) },
                                    set: { monitor.setPinned(p, $0) }))
    }
}

private func clockText(_ date: Date) -> String {
    date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(Locale(identifier: "en_GB")))
}

struct UsageSection: View {
    @ObservedObject var monitor: UsageMonitor

    var body: some View {
        let rows = monitor.displayed
        if !rows.isEmpty {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Text(L("AI usage", "AI 用量")).fontWeight(.semibold)
                    if !monitor.busy.isEmpty {
                        Text(L("Refreshing…", "刷新中…"))
                    } else if let last = monitor.lastCheck {
                        Text(clockText(last)).monospacedDigit()
                    }
                    Button { monitor.refresh() } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 17, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Refresh now · Automatic every 5 minutes", "立即刷新 · 每 5 分钟自动刷新"))
                    Spacer()
                    if rows.contains(where: { monitor.readings[$0] != nil }) {
                        Text(L("Remaining", "剩余"))
                        Text(L("Resets", "重置时间")).frame(width: 85, alignment: .trailing)
                    }
                }
                .foregroundColor(.secondary)
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                VStack(spacing: 0) {
                    ForEach(rows, id: \.self) { p in
                        let continuation = p == .gemini && rows.contains(.web) && monitor.label(.web) == monitor.label(.gemini)
                        if p != rows.first && !continuation { Divider().padding(.horizontal, 12) }
                        UsageRow(monitor: monitor, p: p, continuation: continuation)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
                .padding(.bottom, 7)
            }
        }
    }
}

private struct UsageRow: View {
    @ObservedObject var monitor: UsageMonitor
    let p: UsageProvider
    let continuation: Bool
    @StateObject private var hover = Flag()

    private var reading: UsageReading? { monitor.readings[p]?.current(at: Date()) }
    private var detail: String? {
        switch p {
        case .codex: return "Codex"
        case .claude: return L("Desktop", "桌面版")
        case .web: return reading.map { "Web · " + clockText($0.sampled) }
        case .gemini: return "Antigravity"
        case .cursor: return nil
        }
    }

    private var tip: String {
        var lines = [p.source]
        if let label = p.label { lines.append(L("Plan label from Settings: \(label)", "设置里的套餐标签：\(label)")) }
        if let reading {
            lines.append(L("Sampled at ", "采样时间 ") + clockText(reading.sampled))
            lines.append(L("Right-click to show this percentage in the menu bar.", "右键可将这个百分比显示在菜单栏。"))
        }
        if p == .gemini { lines.append(L("Gemini models in Antigravity only.", "仅为 Antigravity 的 Gemini 模型额度。")) }
        if p == .web { lines.append(L("Web snapshot · Set up automatic updates under AI Usage.", "网页快照 · 在「AI 用量」中设置自动更新。")) }
        if p == .claude && reading == nil {
            lines.append(L("No quota reported. Approximate time in Claude Desktop today, excluding the browser and CLI.",
                           "未提供额度。仅估算本机 Claude 桌面版今日前台时长，不含网页和命令行。"))
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button {
            if p == .claude && reading == nil,
               let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
                NSWorkspace.shared.open(app)
            } else { NSWorkspace.shared.open(p.dashboard) }
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    if !continuation {
                        HStack(spacing: 5) {
                            Text(p.title).font(.system(size: 12, weight: .semibold))
                            if let plan = monitor.label(p) {
                                Text(plan).font(.caption.weight(.medium)).foregroundColor(.secondary)
                            }
                        }
                    }
                    if let detail { Text(detail).font(.caption).foregroundColor(.secondary) }
                }
                .frame(width: 111, alignment: .leading)
                if let reading {
                    VStack(spacing: 4) {
                        ForEach(reading.windows.indices, id: \.self) { i in meter(reading.windows[i]) }
                    }
                } else {
                    Spacer()
                    Text(monitor.fallback(p)).font(.caption).foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, continuation ? 4 : 9)
            .padding(.bottom, 9)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hover.on ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(tip)
        .contextMenu {
            if reading != nil {
                PinToggle(monitor: monitor, p: p, title: L("Show in Menu Bar", "显示在菜单栏"))
            }
            Button(L("Hide from Panel", "从面板隐藏")) { monitor.setEnabled(p, false) }
        }
    }

    private func meter(_ window: UsageWindow) -> some View {
        let color: Color = window.remaining <= 10 ? .red : (window.remaining <= 25 ? .orange : .teal)
        return HStack(spacing: 5) {
            Text(window.label).frame(width: 30, alignment: .leading).foregroundColor(.secondary)
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.16))
                    Capsule().fill(color).frame(width: box.size.width * window.remaining / 100)
                }
            }.frame(height: 5)
            Text(window.percent).fontWeight(.semibold)
                .foregroundColor(window.remaining <= 25 ? color : .primary)
                .frame(width: 40, alignment: .trailing)
            Text(window.resetText).foregroundColor(.secondary).frame(width: 85, alignment: .trailing)
        }
        .lineLimit(1)
        .font(.caption.monospacedDigit())
        .accessibilityElement(children: .combine)
    }
}
