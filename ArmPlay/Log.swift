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
    var text: String { lines.joined(separator: "\n") }
    func clear() { lines = []; try? FileManager.default.removeItem(at: file) }
}
