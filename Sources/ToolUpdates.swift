import Foundation

/// Only user-selected tools are looked up, and only their own update commands run.
/// Never edit a CLI inside a signed application bundle.
enum CommandLineTool: String, CaseIterable {
    case claude, codex, agy

    var name: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .agy: return "Antigravity"
        }
    }

    var command: String { rawValue + " update" }

    enum Route: Equatable {
        case missing
        case managed(URL)
        case standalone(String)
        case unsupported
    }

    static func bundledApp(containing path: String) -> URL? {
        guard let boundary = path.range(of: ".app/Contents/") else { return nil }
        return URL(fileURLWithPath: String(path[..<boundary.lowerBound]) + ".app", isDirectory: true)
    }

    func locate() -> Route {
        let result = runInUserShell("command -v \(rawValue)", timeout: 10)
        guard result.status == 0, let path = result.output.split(whereSeparator: \.isNewline).last.map(String.init),
              path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else { return .missing }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        if let app = Self.bundledApp(containing: resolved) { return .managed(app) }
        // An old CLI may accept "update" as a prompt. Only use a named subcommand.
        let help = runInUserShell("\(shellQuote(path)) --help", timeout: 10)
        guard help.status == 0, help.output.range(of: #"(?m)^[ \t]+update(?:\|upgrade)?[ \t]"#,
                                                 options: .regularExpression) != nil else { return .unsupported }
        return .standalone(path)
    }

    func install(at path: String) -> (ok: Bool, message: String) {
        guard locate() == .standalone(path) else {
            return (false, L("The installation changed. Select the tool again.", "安装位置已变化，请重新选择工具。"))
        }
        let result = runInUserShell("\(shellQuote(path)) update", timeout: 300)
        let output = result.output.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline).suffix(8).joined(separator: "\n")
        return (result.status == 0, String(output.suffix(800)))
    }
}
