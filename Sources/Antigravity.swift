import Foundation
import Darwin

/// A command-line conversation ID identifies only the initial request. The CLI
/// can switch conversations later, so this is never proof of the active one.
struct Antigravity {
    let conversation: String?

    static func validID(_ value: String) -> Bool {
        value.utf8.count == 36 && UUID(uuidString: value)?.uuidString.lowercased() == value.lowercased()
    }

    /// Accept a known interactive invocation only. Consume each option's value
    /// as a single argument: a prompt or project name may itself look like flags.
    static func interactive(_ argv: [String]) -> Self? {
        guard let executable = argv.first, (executable as NSString).lastPathComponent == "agy" else { return nil }
        var rest = argv.dropFirst()
        var id: String?
        var ambiguous = false
        while let argument = rest.popFirst() {
            guard !argument.isEmpty else { return nil }
            let parts = argument.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let flag = String(parts[0])
            switch flag {
            case "--continue", "-c", "--new-project", "--remote-agent":
                ambiguous = true
            case "--sandbox", "--no-server", "--server", "--remote-control", "--dangerously-skip-permissions":
                continue
            case "--conversation", "--resume", "-r", "--add-dir", "--agent", "--effort",
                 "--log-file", "--mode", "--model", "--project", "--settings", "--prompt-interactive", "-i":
                let value = parts.count == 2 ? String(parts[1]) : rest.popFirst()
                guard let value, !value.isEmpty, parts.count == 2 || !value.hasPrefix("-") else { return nil }
                if ["--conversation", "--resume", "-r"].contains(flag) {
                    if id != nil || !validID(value) { ambiguous = true }
                    else { id = value }
                }
            default:
                // Includes subcommands, --hub, --print, -p, --prompt and unknown modes.
                return nil
            }
        }
        return Self(conversation: ambiguous ? nil : id)
    }

    static func detect(_ proc: Proc) -> Self? {
        guard proc.tty != "??", (proc.comm as NSString).lastPathComponent == "agy" else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(proc.pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pgid > 0, info.pbi_pgid == info.e_tpgid,
              let path = executablePath(proc.pid), (path as NSString).lastPathComponent == "agy" else { return nil }

        // ps flattens quoted values and loses argument boundaries. Decode exactly
        // argc elements of the Darwin process record, never its environment.
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, proc.pid]
        var sizeNeeded = Int(ARG_MAX)
        var bytes = [UInt8](repeating: 0, count: sizeNeeded)
        guard sysctl(&mib, 3, &bytes, &sizeNeeded, nil, 0) == 0,
              let argv = arguments(bytes.prefix(sizeNeeded)) else { return nil }
        return interactive(argv)
    }

    static func arguments(_ record: ArraySlice<UInt8>) -> [String]? {
        guard record.count > 4 else { return nil }
        let count = record.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard (1...512).contains(count), let end = record.dropFirst(4).firstIndex(of: 0) else { return nil }
        var rest = record[end...].drop(while: { $0 == 0 })
        var argv: [String] = []
        for _ in 0..<count {
            guard let stop = rest.firstIndex(of: 0), let value = String(bytes: rest[..<stop], encoding: .utf8) else { return nil }
            argv.append(value)
            rest = rest[(stop + 1)...]
        }
        return argv
    }
}
