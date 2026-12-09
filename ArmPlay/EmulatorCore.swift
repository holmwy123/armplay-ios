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
    /// folder names that mean this console (lower case)
    var folders: [String] = []
}

enum Systems {
    static func byId(_ id: String) -> SystemInfo? { all.first { $0.id == id } }
    /// every console ArmPlay on Android knows, so the folders and sorting work for all of them (core: nil = can't play it yet)
    static let all: [SystemInfo] = [
        SystemInfo(id: "gc", title: "GameCube", extensions: ["iso", "gcm", "gcz", "rvz", "ciso", "dol", "elf"], plan: "tryout", core: "Dolphin", libretro: "Nintendo - GameCube", folders: ["gamecube", "gc", "ngc", "nintendo gamecube"]),
        SystemInfo(id: "wii", title: "Wii", extensions: ["iso", "wbfs", "rvz", "gcz", "ciso", "wad", "wia"], plan: "tryout", core: "Dolphin", libretro: "Nintendo - Wii", folders: ["wii", "nintendo wii"]),
        SystemInfo(id: "wiiu", title: "Wii U", extensions: ["wua", "wud", "wux", "rpx"], plan: "tryout", core: nil, libretro: "Nintendo - Wii U", folders: ["wii u", "wiiu"]),
        SystemInfo(id: "switch", title: "Switch", extensions: ["nsp", "xci", "nca", "nro"], plan: "later", core: nil, libretro: "Nintendo - Nintendo Switch", folders: ["switch", "nintendo switch", "nsw"]),
        SystemInfo(id: "xbox", title: "Xbox", extensions: ["iso", "xiso"], plan: "later", core: nil, libretro: "Microsoft - Xbox", folders: ["xbox", "original xbox", "microsoft xbox"]),
        SystemInfo(id: "x360", title: "Xbox 360", extensions: ["iso", "xex", "zar"], plan: "later", core: nil, libretro: "Microsoft - Xbox 360", folders: ["xbox 360", "x360", "xbox360", "360"]),
        SystemInfo(id: "3ds", title: "3DS", extensions: ["3ds", "cia", "cci", "cxi", "3dsx", "app", "z3dsx"], plan: "tryout", core: nil, libretro: "Nintendo - Nintendo 3DS", folders: ["3ds", "n3ds", "nintendo 3ds"]),
        SystemInfo(id: "ds", title: "DS", extensions: ["nds", "dsi", "zip", "7z"], plan: "now", core: "MelonDS", libretro: "Nintendo - Nintendo DS", folders: ["ds", "nds", "nintendo ds"]),
        SystemInfo(id: "gba", title: "Game Boy Advance", extensions: ["gba", "zip", "7z"], plan: "now", core: "mGBA", libretro: "Nintendo - Game Boy Advance", folders: ["game boy advance", "gba"]),
        SystemInfo(id: "gb", title: "Game Boy", extensions: ["gb", "zip", "7z"], plan: "now", core: "mGBA", libretro: "Nintendo - Game Boy", folders: ["game boy", "gb"]),
        SystemInfo(id: "gbc", title: "Game Boy Color", extensions: ["gbc", "gb", "zip", "7z"], plan: "now", core: "mGBA", libretro: "Nintendo - Game Boy Color", folders: ["game boy color", "gbc"]),
        SystemInfo(id: "nes", title: "NES", extensions: ["nes", "fds", "unf", "zip", "7z"], plan: "now", core: "QuickNES", libretro: "Nintendo - Nintendo Entertainment System", folders: ["nes", "famicom", "nintendo entertainment system"]),
        SystemInfo(id: "snes", title: "SNES", extensions: ["sfc", "smc", "zip", "7z"], plan: "now", core: "Bsnes", libretro: "Nintendo - Super Nintendo Entertainment System", folders: ["snes", "super nintendo", "super nes", "sfc"]),
        SystemInfo(id: "n64", title: "N64", extensions: ["n64", "z64", "v64", "zip", "7z"], plan: "now", core: "Mupen64Plus", libretro: "Nintendo - Nintendo 64", folders: ["n64", "nintendo 64"]),
        SystemInfo(id: "psx", title: "PS1", extensions: ["cue", "chd", "pbp", "m3u", "iso", "img", "ecm"], plan: "now", core: "PCSX", libretro: "Sony - PlayStation", folders: ["ps1", "psx", "playstation", "playstation 1"]),
        SystemInfo(id: "ps2", title: "PS2", extensions: ["iso", "chd", "cso", "gz", "bin"], plan: "later", core: nil, libretro: "Sony - PlayStation 2", folders: ["ps2", "playstation 2"]),
        SystemInfo(id: "psp", title: "PSP", extensions: ["iso", "cso", "pbp", "chd"], plan: "now", core: nil, libretro: "Sony - PlayStation Portable", folders: ["psp", "playstation portable"]),
        SystemInfo(id: "vita", title: "PS Vita", extensions: ["vpk", "zip", "psvita"], plan: "later", core: nil, libretro: "Sony - PlayStation Vita", folders: ["ps vita", "psvita", "vita", "playstation vita"]),
        SystemInfo(id: "ps4", title: "PS4", extensions: [], plan: "later", core: nil, libretro: "Sony - PlayStation 4", folders: ["ps4", "playstation 4"]),
        SystemInfo(id: "ps3", title: "PS3", extensions: ["iso"], plan: "later", core: nil, libretro: "Sony - PlayStation 3", folders: ["ps3", "playstation 3"]),
        SystemInfo(id: "genesis", title: "Genesis", extensions: ["md", "gen", "smd", "bin", "zip", "7z"], plan: "later", core: "PicoDrive", libretro: "Sega - Mega Drive - Genesis", folders: ["genesis", "megadrive", "mega drive", "md", "sega genesis"]),
        SystemInfo(id: "sms", title: "Master System", extensions: ["sms", "zip", "7z"], plan: "later", core: "PicoDrive", libretro: "Sega - Master System - Mark III", folders: ["master system", "mastersystem", "sms"]),
        SystemInfo(id: "gg", title: "Game Gear", extensions: ["gg", "zip", "7z"], plan: "later", core: "PicoDrive", libretro: "Sega - Game Gear", folders: ["game gear", "gamegear", "gg"]),
        SystemInfo(id: "segacd", title: "Sega CD", extensions: ["cue", "chd", "iso", "m3u"], plan: "later", core: "PicoDrive", libretro: "Sega - Mega-CD - Sega CD", folders: ["sega cd", "segacd", "mega cd", "megacd"]),
        SystemInfo(id: "pce", title: "TurboGrafx-16", extensions: ["pce", "cue", "chd", "zip", "7z"], plan: "later", core: "PCEFast", libretro: "NEC - PC Engine - TurboGrafx 16", folders: ["turbografx-16", "turbografx 16", "turbografx", "tg16", "pc engine", "pcengine", "pce"]),
        SystemInfo(id: "atari2600", title: "Atari 2600", extensions: ["a26", "bin", "zip", "7z"], plan: "later", core: "Stella", libretro: "Atari - 2600", folders: ["atari 2600", "atari2600", "2600"]),
        SystemInfo(id: "atari7800", title: "Atari 7800", extensions: ["a78", "bin", "zip", "7z"], plan: "later", core: "ProSystem", libretro: "Atari - 7800", folders: ["atari 7800", "atari7800", "7800"]),
        SystemInfo(id: "lynx", title: "Atari Lynx", extensions: ["lnx", "zip", "7z"], plan: "later", core: "Handy", libretro: "Atari - Lynx", folders: ["atari lynx", "lynx"]),
        SystemInfo(id: "ngp", title: "Neo Geo Pocket", extensions: ["ngp", "ngc", "zip", "7z"], plan: "later", core: "NeoGeoPocket", libretro: "SNK - Neo Geo Pocket Color", folders: ["neo geo pocket", "neogeo pocket", "ngp", "ngpc"]),
        SystemInfo(id: "wswan", title: "WonderSwan", extensions: ["ws", "wsc", "zip", "7z"], plan: "later", core: "WonderSwan", libretro: "Bandai - WonderSwan Color", folders: ["wonderswan", "wswan", "wsc"]),
        SystemInfo(id: "arcade", title: "Arcade", extensions: ["zip", "7z"], plan: "later", core: nil, libretro: "FBNeo - Arcade Games", folders: ["arcade", "fbneo", "neogeo", "neo geo", "cps1", "cps2", "cps3"]),
    ]
}
