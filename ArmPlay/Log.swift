import Foundation
import SwiftUI

/// ArmPlay's own log (the iPhone's version of the Party log): shown in Settings > Log, copied or shared from there, and kept in
/// Documents/emulator-log.txt so it can be read in the Files app. Troubleshooting without a Mac depends on this.
final class Log: ObservableObject {
    static let shared = Log()
    @Published private(set) var lines: [String] = []
    private let queue = DispatchQueue(label: "armplay.log")
    private let file: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("emulator-log.txt")

    static func note(_ s: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) \(s)"
        shared.queue.async {
            if let h = try? FileHandle(forWritingTo: shared.file) { h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); try? h.close() }
            else { try? (line + "\n").write(to: shared.file, atomically: true, encoding: .utf8) }
        }
        DispatchQueue.main.async { shared.lines.append(line); if shared.lines.count > 500 { shared.lines.removeFirst(100) } }
    }
    /// waits until everything noted so far is in the file (before a step that may crash the app)
    static func flush() { shared.queue.sync { } }
    var text: String { lines.joined(separator: "\n") }
    func clear() { lines = []; try? FileManager.default.removeItem(at: file) }
}

/// a crash (signal) writes what it can to Documents/crash-log.txt before the app goes down: where it was, in the core or in ArmPlay
enum CrashLog {
    private static var fd: Int32 = -1
    static func install() {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("crash-log.txt")
        if let old = try? String(contentsOf: url), !old.isEmpty {
            // the crash report, and what the run noted before it (the log on screen starts over at every launch)
            let prev = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("emulator-log.txt")
            let tail = ((try? String(contentsOf: prev)) ?? "").split(separator: "\n").suffix(60).map { String($0.prefix(300)) }.joined(separator: "\n")
            Log.note("the last run ended in a crash:\n" + old.prefix(3000) + "\nits log before the crash:\n" + tail)
            try? FileManager.default.removeItem(at: url)
        }
        fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        for sig in [SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP] {
            signal(sig) { s in
                var buf = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
                let msg = "signal \(s)\n"; _ = msg.withCString { write(CrashLog.fd, $0, strlen($0)) }
                let n = backtrace(&buf, 64); backtrace_symbols_fd(&buf, n, CrashLog.fd)
                signal(s, SIG_DFL); raise(s)
            }
        }
    }
}

/// where a core's own log lines arrive (see LogBridge.c); only the first lines of a run, so the log stays readable
private var coreLogLines = 0
@_cdecl("armplay_log_line")
func armplayLogLine(_ p: UnsafePointer<CChar>?) {
    guard let p = p else { return }
    coreLogLines += 1
    if coreLogLines > 300 { return }
    Log.note("core says: " + String(cString: p).trimmingCharacters(in: .whitespacesAndNewlines)); Log.flush()          // (written out at once: the app may crash next)
}
