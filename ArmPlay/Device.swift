import Foundation
import UIKit

/// What this phone can do. The big question for the emulators: may this app run code it makes itself (JIT)?
enum Device {
    // csops is in the system library but not in the headers. CS_DEBUGGED is set when a debugger (or a JIT enabler like
    // SideStore's) is attached, which is what lets the app make executable memory.
    @_silgen_name("csops") private static func csops(_ pid: pid_t, _ ops: UInt32, _ useraddr: UnsafeMutableRawPointer?, _ usersize: Int) -> Int32

    static var jitAvailable: Bool {
        var flags: UInt32 = 0
        guard csops(getpid(), 0, &flags, MemoryLayout<UInt32>.size) == 0 else { return false }
        return flags & 0x10000000 != 0          // CS_DEBUGGED
    }

    static var modelCode: String {
        var size = 0; sysctlbyname("hw.machine", nil, &size, nil, 0)
        var m = [CChar](repeating: 0, count: max(size, 1)); sysctlbyname("hw.machine", &m, &size, nil, 0)
        return String(cString: m)
    }
    static var memoryGB: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 }
    static var summary: String {
        "\(modelCode), iOS \(UIDevice.current.systemVersion), \(String(format: "%.1f", memoryGB)) GB, JIT \(jitAvailable ? "on" : "off")"
    }
}
