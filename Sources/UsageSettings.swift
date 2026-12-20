import SwiftUI

/// Keep the window alive while a connection opens another window or the browser.
final class UsageSettingsWindow {
    static let shared = UsageSettingsWindow()
    private var window: NSWindow?

    func show(monitor: UsageMonitor, connect: @escaping () -> Void, setupWeb: @escaping () -> Void) {
        guard !monitor.isSample else { return }
        monitor.checkCodeConnection()
        let view = SourceSettings(monitor: monitor, connect: connect, setupWeb: setupWeb,
                                  done: { [weak self] in self?.window?.close() })
        let w = window ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                                   backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = L("ReTerm · Data Sources & Menu Bar", "ReTerm · 数据来源与菜单栏")
        let host = NSHostingController(rootView: view)
        w.contentViewController = host
        w.setContentSize(host.view.fittingSize)
        if window == nil { w.center() }
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

private struct SourceSettings: View {
    @ObservedObject var monitor: UsageMonitor
    let connect: () -> Void
    let setupWeb: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Menu bar", "菜单栏")).font(.headline)
                Spacer()
                Button(L("Icon Only", "仅显示图标")) { monitor.selection = MenuBarSelection() }
                    .disabled(monitor.selection.iconOnly)
            }
            HStack(spacing: 5) {
                Image(systemName: "arrow.uturn.backward.square")
                ForEach(monitor.enabled, id: \.self) { p in
                    if monitor.selection.providers.contains(p), let quota = monitor.current(p)?.lowest {
                        if monitor.selection.providers.count > 1 || monitor.selection.showWaiting {
                            Image(systemName: p.symbol)
                        }
                        Text(quota.percent).monospacedDigit()
                    }
                }
                Spacer()
                Toggle(L("Show waiting session count", "显示待处理会话数"), isOn: $monitor.selection.showWaiting)
                    .toggleStyle(.checkbox)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045)))
            Text(L("AI sources", "AI 数据来源")).font(.headline)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(L("Monitor", "监测")).frame(width: 50)
                    Text(L("Source", "来源"))
                    Spacer()
                    Text(L("Panel", "面板")).frame(width: 52)
                    Text(L("Menu bar", "菜单栏")).frame(width: 68)
                    Text(L("Plan label", "套餐标签")).frame(width: 95)
                }
                .font(.caption.weight(.medium)).foregroundColor(.secondary)
                .padding(.vertical, 5)
                ForEach(UsageProvider.allCases, id: \.self) { p in
                    Divider()
                    SourceControls(monitor: monitor, p: p, connect: connect, setupWeb: setupWeb)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.035)))
            Text(L("Hiding a source in the panel keeps its menu bar setting. Only fresh percentages appear. Changing the plan label only affects how ReTerm displays it.",
                   "隐藏面板条目不会取消菜单栏选择。只有有效的百分比才会显示。修改套餐标签只影响 ReTerm 的显示。"))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("Refresh All", "全部刷新")) { monitor.refresh() }
                    .disabled(monitor.enabled.isEmpty || !monitor.busy.isEmpty)
                Spacer()
                Button(L("Done", "完成"), action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 636)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SourceControls: View {
    @ObservedObject var monitor: UsageMonitor
    let p: UsageProvider
    let connect: () -> Void
    let setupWeb: () -> Void
    private var on: Bool { monitor.enabled.contains(p) }
    private var ready: Bool { monitor.current(p) != nil }
    private var status: String {
        if !on {
            switch p {
            case .codex: return L("Checks Codex CLI limits", "查询 Codex CLI 额度")
            case .claudeCode:
                return monitor.codeConnected ? L("Status line connected · Off", "已连接状态行 · 未监测")
                    : L("CLI plan and local status line", "命令行套餐与本机状态行")
            case .claude: return L("Quota and local foreground time", "额度与本机前台时长")
            case .web: return L("Optional Chrome extension", "通过可选的 Chrome 扩展读取")
            case .gemini: return L("Gemini models via agy", "通过 agy 读取 Gemini 模型额度")
            case .cursor: return CursorUsage.shared.connected ? L("Connected · Off", "已连接 · 未启用")
                : L("Separate sign-in", "需要单独登录")
            }
        }
        if monitor.busy.contains(p) { return L("Checking…", "查询中…") }
        if let quota = monitor.current(p)?.lowest {
            return quota.period + " · " + L(quota.percent + " left", "剩余 " + quota.percent)
        }
        return monitor.message(p)
    }

    var body: some View {
        HStack(spacing: 10) {
            Toggle(p.name, isOn: Binding(get: { on }, set: {
                if $0 && p == .cursor && !CursorUsage.shared.connected { connect() }
                else { monitor.setEnabled(p, $0) }
            }))
            .labelsHidden().toggleStyle(.switch).controlSize(.small).frame(width: 50)
            .accessibilityLabel(L("Monitor ", "监测 ") + p.name)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: p.symbol).frame(width: 17)
                    Text(p == .codex ? p.source : p.name).fontWeight(.medium)
                    if p == .claudeCode, on, let plan = monitor.label(p) {
                        Text(plan).font(.caption).foregroundColor(.secondary)
                    }
                    if p == .web || p == .cursor {
                        Text(L("Beta", "测试版")).font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer(minLength: 2)
                    if on && !ready && !monitor.busy.contains(p) && monitor.status(p) != .disconnected {
                        Button(L("Retry", "重试")) { monitor.refresh(p) }.buttonStyle(.link)
                    }
                }
                HStack(spacing: 6) {
                    Text(status).lineLimit(1).foregroundColor(.secondary)
                    Spacer(minLength: 0)
                    connections
                }.font(.caption).buttonStyle(.link)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(L("Panel", "面板"), isOn: Binding(
                get: { on && !monitor.hidden.contains(p) },
                set: { monitor.setVisible(p, $0) }))
                .labelsHidden().toggleStyle(.checkbox).frame(width: 52).disabled(!on)
                .accessibilityLabel(p.name + L(" in panel", " 面板显示"))
            Toggle(L("Menu bar", "菜单栏"), isOn: Binding(
                get: { on && monitor.selection.providers.contains(p) },
                set: { monitor.setPinned(p, $0) }))
                .labelsHidden().toggleStyle(.checkbox).frame(width: 68)
                .disabled(!on || (!ready && !monitor.selection.providers.contains(p)))
                .accessibilityLabel(p.name + L(" in menu bar", " 菜单栏显示"))
            Picker(p.name, selection: Binding(
                get: { monitor.labels[p] ?? "" },
                set: { monitor.setLabel($0.isEmpty ? nil : $0, for: p) })) {
                    Text(L("Automatic", "自动")).tag("")
                    ForEach(["Free", "Plus", "Pro", "Pro+", "Max", "Ultra", "Team"], id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 95).disabled(!on)
                .accessibilityLabel(p.name + L(" plan label", " 套餐标签"))
        }
        .controlSize(.small)
        .frame(height: 54)
        .help(monitor.lastSuccess[p].map { L("Last success ", "上次成功 ") + timeLabel($0) } ?? status)
    }

    @ViewBuilder private var connections: some View {
        if p == .cursor {
            if CursorUsage.shared.connected {
                if on && !ready {
                    Button(L("Sign in", "登录"), action: connect).disabled(monitor.busy.contains(p))
                }
                Button(L("Disconnect", "断开连接")) { monitor.disconnectCursor() }
            } else {
                Button(L("Connect…", "连接…"), action: connect).disabled(monitor.busy.contains(p))
            }
        } else if p == .claudeCode && (on || monitor.codeConnected) {
            Button(monitor.codeConnected ? L("Disconnect…", "断开状态行…") : L("Connect Status Line…", "连接状态行…")) {
                monitor.configureClaudeCode()
            }.disabled(monitor.busy.contains(p))
        } else if p == .web {
            Button(L("Set Up Chrome…", "设置 Chrome…"), action: setupWeb)
        }
    }
}
