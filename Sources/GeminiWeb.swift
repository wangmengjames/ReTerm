import Foundation

/// Receives only usage-window fields from the optional Chrome extension. The browser keeps
/// the Google sign-in. No local server, access to Chrome data, or script in a chat is needed.
enum GeminiWeb {
    static let origin = "chrome-extension://laccofhfagccmbjikdaclmlnjhnhehag/"
    static let host = "io.github.reterm.gemini"
    private static let snapshot = Paths.support.appendingPathComponent("gemini-web.json")
    static let registration = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts/\(host).json")

    static func install(from source: URL, executable: String) throws -> URL {
        // Chrome can add metadata to unpacked extensions. Keep that outside the signed bundle.
        let directory = Paths.support.appendingPathComponent("GeminiBridge", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in ["manifest.json", "content.js", "worker.js"] {
            try Data(contentsOf: source.appendingPathComponent(file)).write(to: directory.appendingPathComponent(file), options: .atomic)
        }
        let config: [String: Any] = ["name": host, "description": "Gemini usage for ReTerm",
                                     "path": executable, "type": "stdio", "allowed_origins": [origin]]
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
        try FileManager.default.createDirectory(at: registration.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: registration, options: .atomic)
        return directory
    }

    struct Report: Codable {
        struct Item: Codable {
            let label: String
            let used: Double
            let reset: String?
        }
        let type: String
        let windows: [Item]

        func reading(at sampled: Date) -> UsageReading? {
            guard type == "gemini-web", (1...2).contains(windows.count),
                  Set(windows.map(\.label)).count == windows.count else { return nil }
            var values: [UsageWindow] = []
            for item in windows {
                guard ["5h", "7d"].contains(item.label), (0...100).contains(item.used),
                      (item.reset?.count ?? 0) < 80 else { return nil }
                let reset = item.reset.flatMap { GeminiWeb.resetTime($0, from: sampled) }
                values.append(UsageWindow(label: item.label, remaining: 100 - item.used, reset: reset))
            }
            return UsageReading(plan: nil, sampled: sampled, windows: values)
        }
    }

    /// Chinese resets arrive in the same local format as English. Resolve
    /// day and year rollover here, without guessing an unrecognised reset.
    static func resetTime(_ text: String, from now: Date) -> Date? {
        let calendar = Calendar(identifier: .gregorian)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        let clean = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let weekly = clean.hasPrefix("resets on ")
        guard weekly || clean.hasPrefix("resets at ") else { return nil }
        let clocks = ["h:mm a", "HH:mm"]
        let days = ["d MMM", "MMM d", "d MMM yyyy", "MMM d, yyyy", "MMM d yyyy", "d MMM, yyyy"]
        let formats = weekly ? days.flatMap { day in clocks.map { day + " 'at' " + $0 } } : clocks
        for format in formats {
            f.dateFormat = format
            f.defaultDate = calendar.startOfDay(for: now)
            guard var time = f.date(from: String(clean.dropFirst(10))) else { continue }
            if time <= now {
                guard !format.contains("yyyy"), let next = calendar.date(byAdding: weekly ? .year : .day, value: 1, to: time) else { continue }
                time = next
            }
            if time.timeIntervalSince(now) <= (weekly ? 169 : 6) * 3600 { return time }
        }
        return nil
    }

    static func read(now: Date = Date()) -> UsageReading? {
        guard let data = try? Data(contentsOf: snapshot), data.count < 4096,
              let value = try? JSONDecoder().decode(UsageReading.self, from: data),
              (1...2).contains(value.windows.count),
              Set(value.windows.map(\.label)).count == value.windows.count,
              value.windows.allSatisfy({ (0...100).contains($0.remaining) && ["5h", "7d"].contains($0.label) }) else { return nil }
        return value.current(at: now)
    }

    static func accept(_ data: Data, now: Date = Date()) -> Bool {
        guard data.count <= 4096, let report = try? JSONDecoder().decode(Report.self, from: data),
              let reading = report.reading(at: now) else { return false }
        do {
            try JSONEncoder().encode(reading).write(to: snapshot, options: .atomic)
            return true
        } catch { return false }
    }

    /// Chrome sends one length-prefixed JSON message to this short-lived process.
    static func receive() {
        let input = FileHandle.standardInput
        let header = input.readData(ofLength: 4)
        guard header.count == 4 else { return }
        let length = header.withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
        guard (1...4096).contains(length) else { return }
        let body = input.readData(ofLength: length)
        let ok = body.count == length && UsageProvider.web.enabled && accept(body)
        let response = Data((ok ? #"{"ok":true}"# : #"{"ok":false}"#).utf8)
        var count = UInt32(response.count).littleEndian
        let prefix = withUnsafeBytes(of: &count) { Data($0) }
        try? FileHandle.standardOutput.write(contentsOf: prefix + response)
    }
}
