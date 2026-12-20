import SwiftUI

func timeLabel(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Lang.locale
    f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : L("d MMM HH:mm", "M/d HH:mm")
    return f.string(from: date)
}

extension UsageWindow {
    var period: String {
        guard Lang.isChinese, let unit = label.last, let amount = Int(label.dropLast()),
              let text = ["h": "小时", "d": "天", "m": "分钟"][String(unit)] else { return label }
        return "\(amount) \(text)"
    }

    var tint: Color { remaining <= 10 ? .red : (remaining <= 25 ? .orange : .teal) }
}

private extension UsageMonitor {
    func pinBinding(_ p: UsageProvider) -> Binding<Bool> {
        Binding(get: { self.selection.providers.contains(p) }, set: { self.setPinned(p, $0) })
    }

    func summary(_ p: UsageProvider) -> String {
        let name = p == .codex ? "ChatGPT" : (p == .gemini ? L("Gemini models", "Gemini 模型") : p.name)
        return [name, label(p)].compactMap { $0 }.joined(separator: " · ")
    }

    func missing(_ p: UsageProvider) -> String {
        guard let date = lastSuccess[p] else { return message(p) }
        return message(p) + L(" · Last success ", " · 上次成功 ") + timeLabel(date)
    }
}

struct UsageSection: View {
    @ObservedObject var monitor: UsageMonitor
    var manage: () -> Void = {}
    @StateObject private var disclosure = Disclosure()

    private final class Disclosure: ObservableObject {
        @Published var selected: UsageProvider?
    }

    var body: some View {
        let rows = monitor.displayed
        let activity = monitor.showActivity
        if !rows.isEmpty {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(L("Remaining quota", "剩余额度")).fontWeight(.semibold).foregroundColor(.secondary)
                    Spacer()
                    if !monitor.isSample {
                        Button(L("Manage Sources", "管理来源"), action: manage)
                            .buttonStyle(.link)
                        Button { monitor.refresh() } label: {
                            Image(systemName: "arrow.clockwise").frame(width: 18, height: 18).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!monitor.busy.isEmpty)
                        .help(L("Refresh now · Checks every 5 minutes", "立即刷新 · 每 5 分钟自动检查"))
                    }
                }
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                ForEach(rows, id: \.self) { p in
                    if let value = monitor.current(p), let lowest = value.lowest {
                        QuotaRow(monitor: monitor, p: p, reading: value, lowest: lowest, selected: $disclosure.selected)
                    } else {
                        missingRow(p)
                    }
                }
                if activity {
                    HStack(spacing: 8) {
                        Image(systemName: "clock").frame(width: 18)
                        Text(L("Claude Desktop · active today", "Claude 桌面版 · 今日前台时长"))
                        Spacer()
                        Text(monitor.duration).monospacedDigit()
                    }
                    .font(.caption).foregroundColor(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .help(L("Local foreground time only. Excludes Claude Code and browser activity.",
                            "仅估算本机桌面版前台时长，不含 Claude Code 或网页。"))
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func missingRow(_ p: UsageProvider) -> some View {
        HStack(spacing: 8) {
            Image(systemName: p.symbol).frame(width: 18).foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(p.name)
                    if let label = monitor.label(p) { Text(label).font(.caption).foregroundColor(.secondary) }
                }
                Text(monitor.missing(p)).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            if !monitor.isSample && !monitor.busy.contains(p) {
                if monitor.status(p) == .disconnected || (p == .web && monitor.lastSuccess[p] == nil) {
                    Button(L("Set Up…", "设置…"), action: manage)
                } else {
                    Button(L("Retry", "重试")) { monitor.refresh(p) }
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }
}

private struct QuotaRow: View {
    @ObservedObject var monitor: UsageMonitor
    let p: UsageProvider
    let reading: UsageReading
    let lowest: UsageWindow
    @Binding var selected: UsageProvider?
    @StateObject private var hover = Flag()

    var body: some View {
        let expanded = selected == p
        VStack(spacing: 0) {
            Button { selected = expanded ? nil : p } label: {
                HStack(spacing: 7) {
                    Image(systemName: p.symbol).frame(width: 18).foregroundColor(.secondary)
                    Text(p.name).lineLimit(1)
                    if p == .claudeCode, let plan = monitor.label(p) {
                        Text(plan).font(.caption).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(lowest.period).font(.caption).foregroundColor(.secondary)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.15))
                        Capsule().fill(lowest.tint).frame(width: 76 * lowest.remaining / 100)
                    }
                    .frame(width: 76, height: 5).accessibilityHidden(true)
                    Text(lowest.percent).monospacedDigit().fontWeight(.semibold)
                        .foregroundColor(lowest.remaining <= 25 ? lowest.tint : .primary)
                        .frame(width: 44, alignment: .trailing)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold)).foregroundColor(.secondary).frame(width: 12)
                }
                .frame(minHeight: 31)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover.on = $0 }
            .help(monitor.summary(p) + L(" · Lowest remaining quota. Click for all windows.",
                                         " · 显示剩余比例最低的周期，点击查看全部额度。"))
            .accessibilityValue(expanded ? L("Expanded", "已展开") : L("Collapsed", "已收起"))
            if expanded { details }
        }
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(expanded || hover.on ? 0.045 : 0)))
        .contextMenu {
            if !monitor.isSample {
                Toggle(L("Show in Menu Bar", "显示在菜单栏"), isOn: monitor.pinBinding(p))
                Button(L("Hide from Panel", "从面板隐藏")) { monitor.setVisible(p, false) }
            }
        }
    }

    private var details: some View {
        VStack(spacing: 6) {
            HStack {
                Text(monitor.summary(p)).fontWeight(.medium)
                Spacer()
                Text(L("Sampled ", "采样于 ") + timeLabel(reading.sampled))
            }.foregroundColor(.secondary)
            ForEach(reading.windows.indices, id: \.self) { i in
                let w = reading.windows[i]
                HStack {
                    Text(w.period + L(" remaining ", " 剩余 ") + w.percent).monospacedDigit()
                    Spacer()
                    Text(w.reset == nil ? L("Reset unknown", "重置时间未知") : L("Resets ", "重置于 ") + w.resetText)
                        .foregroundColor(.secondary)
                }
            }
            if !monitor.isSample {
                HStack(spacing: 10) {
                    Toggle(L("Show in Menu Bar", "显示在菜单栏"), isOn: monitor.pinBinding(p)).toggleStyle(.checkbox)
                    Spacer()
                    Button(L("Refresh", "刷新")) { monitor.refresh(p) }.disabled(monitor.busy.contains(p))
                    if p != .gemini && p != .claudeCode {
                        Button(L("Usage page ↗", "用量页 ↗")) { NSWorkspace.shared.open(p.dashboard) }
                    }
                }.controlSize(.small).buttonStyle(.link)
            }
        }
        .font(.caption)
        .padding(.leading, 33).padding(.trailing, 10).padding(.bottom, 10)
    }
}
