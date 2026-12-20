import Foundation

@main
struct ToolUpdatesTests {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let mock = dir.appendingPathComponent("login-shell")
        try """
        #!/bin/sh
        case "$2" in
          "command -v "*) echo "$TEST_TOOLS/${2##* }";;
          *" --help") echo "  update    Update this command";;
          *" update") echo "$2" >> "$TEST_TOOLS/log";;
          *) exit 11;;
        esac
        """.write(to: mock, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
        setenv("SHELL", mock.path, 1)
        setenv("TEST_TOOLS", dir.path, 1)
        let path = "/Applications/ChatGPT.app/Contents/Resources/CodexCLI.app/Contents/MacOS/codex"
        precondition(CommandLineTool.bundledApp(containing: path)?.path == "/Applications/ChatGPT.app")
        for tool in CommandLineTool.allCases {
            precondition(tool.locate() == .missing)
            let bin = dir.appendingPathComponent(tool.rawValue)
            try FileManager.default.copyItem(at: mock, to: bin)
            precondition(tool.locate() == .standalone(bin.path))
            precondition(tool.install(at: bin.path).ok)
            precondition(!tool.install(at: "/wrong/path").ok)
        }
        let calls = try String(contentsOf: dir.appendingPathComponent("log"), encoding: .utf8)
        precondition(calls.split(separator: "\n").map(String.init) ==
                        CommandLineTool.allCases.map { shellQuote(dir.appendingPathComponent($0.rawValue).path) + " update" })
        print("Tool routing passed for all three CLIs, managed apps and changed paths")
    }
}
