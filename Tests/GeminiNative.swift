import Foundation

// Compiled by GeminiBridge.cjs instead of the app entry point. Chrome invokes
// the actual length-prefixed Swift receiver, but only with an isolated home.
@main
enum GeminiNative {
    static func main() {
        guard let root = ProcessInfo.processInfo.environment["RETERM_HOME"],
              root == URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path,
              CommandLine.arguments.dropFirst().first == GeminiWeb.origin else { exit(2) }
        UserDefaults.standard.register(defaults: ["monitorGeminiWeb": true])
        GeminiWeb.receive()
    }
}

// File routing is the only application stand-in.
enum Paths {
    static let support = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RETERM_HOME"]!)
}
