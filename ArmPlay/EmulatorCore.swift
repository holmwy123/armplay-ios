import Foundation

/// What every emulator in ArmPlay is to the app (the iPhone's version of a libretro core). Cores are linked into the app, never downloaded
/// (the App Store doesn't allow running downloaded code), and run without JIT unless Device.jitAvailable.
protocol EmulatorCore: AnyObject {
    var name: String { get }
    /// file extensions it opens
    var extensions: [String] { get }
    func load(game: URL) throws
    /// one frame of the game, finished before it returns
    func runFrame()
    func setButtons(_ mask: UInt32, port: Int)
    func unload()
}

struct SystemInfo: Identifiable {
    let id: String
    let title: String
    let extensions: [String]
    /// "now" = planned for the first builds; "tryout" = we try it and see how fast it is; "jit" = only with JIT
    let plan: String
    /// the core (a framework inside the app) that plays it; nil until one is built
    var core: String? = nil
}

enum Systems {
    static func byId(_ id: String) -> SystemInfo? { all.first { $0.id == id } }
    static let all: [SystemInfo] = [
        SystemInfo(id: "nes", title: "NES", extensions: ["nes"], plan: "now", core: "QuickNES"),
        SystemInfo(id: "snes", title: "Super NES", extensions: ["sfc", "smc"], plan: "now"),
        SystemInfo(id: "gba", title: "Game Boy Advance", extensions: ["gba"], plan: "now", core: "mGBA"),
        SystemInfo(id: "n64", title: "Nintendo 64", extensions: ["z64", "n64", "v64"], plan: "now"),
        SystemInfo(id: "ds", title: "Nintendo DS", extensions: ["nds"], plan: "now"),
        SystemInfo(id: "psx", title: "PlayStation", extensions: ["cue", "chd", "pbp"], plan: "now"),
        SystemInfo(id: "psp", title: "PSP", extensions: ["iso", "cso"], plan: "now"),
        SystemInfo(id: "gc", title: "GameCube", extensions: ["gcm", "rvz", "iso"], plan: "tryout"),
        SystemInfo(id: "wii", title: "Wii", extensions: ["wbfs", "rvz", "iso"], plan: "tryout"),
        SystemInfo(id: "3ds", title: "Nintendo 3DS", extensions: ["3ds", "cci"], plan: "tryout"),
        SystemInfo(id: "wiiu", title: "Wii U", extensions: ["wud", "wux", "rpx"], plan: "tryout"),
    ]
}
