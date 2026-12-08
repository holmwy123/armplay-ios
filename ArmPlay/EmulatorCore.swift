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
    /// the name of this console's folder in the free libretro box-art sets (thumbnails.libretro.com)
    var libretro: String? = nil
}

enum Systems {
    static func byId(_ id: String) -> SystemInfo? { all.first { $0.id == id } }
    static let all: [SystemInfo] = [
        SystemInfo(id: "nes", title: "NES", extensions: ["nes"], plan: "now", core: "QuickNES", libretro: "Nintendo - Nintendo Entertainment System"),
        SystemInfo(id: "snes", title: "SNES", extensions: ["sfc", "smc"], plan: "now", libretro: "Nintendo - Super Nintendo Entertainment System"),
        SystemInfo(id: "gba", title: "Game Boy Advance", extensions: ["gba"], plan: "now", core: "mGBA", libretro: "Nintendo - Game Boy Advance"),
        SystemInfo(id: "gbc", title: "Game Boy Color", extensions: ["gbc"], plan: "now", core: "mGBA", libretro: "Nintendo - Game Boy Color"),
        SystemInfo(id: "gb", title: "Game Boy", extensions: ["gb"], plan: "now", core: "mGBA", libretro: "Nintendo - Game Boy"),
        SystemInfo(id: "n64", title: "N64", extensions: ["z64", "n64", "v64"], plan: "now", libretro: "Nintendo - Nintendo 64"),
        SystemInfo(id: "ds", title: "DS", extensions: ["nds"], plan: "now", libretro: "Nintendo - Nintendo DS"),
        SystemInfo(id: "psx", title: "PS1", extensions: ["cue", "chd", "pbp"], plan: "now", libretro: "Sony - PlayStation"),
        SystemInfo(id: "psp", title: "PSP", extensions: ["iso", "cso"], plan: "now", libretro: "Sony - PlayStation Portable"),
        SystemInfo(id: "gc", title: "GameCube", extensions: ["gcm", "rvz", "iso"], plan: "tryout", libretro: "Nintendo - GameCube"),
        SystemInfo(id: "wii", title: "Wii", extensions: ["wbfs", "rvz", "iso"], plan: "tryout", libretro: "Nintendo - Wii"),
        SystemInfo(id: "3ds", title: "3DS", extensions: ["3ds", "cci"], plan: "tryout", libretro: "Nintendo - Nintendo 3DS"),
        SystemInfo(id: "wiiu", title: "Wii U", extensions: ["wud", "wux", "rpx"], plan: "tryout", libretro: "Nintendo - Wii U"),
    ]
}
