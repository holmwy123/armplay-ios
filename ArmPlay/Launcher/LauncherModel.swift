import Foundation
import UIKit

/// What ArmPlay remembers about your games (favourites, when you last played, how long). Kept on this iPhone only.
final class GameStats {
    static let shared = GameStats()
    private let d = UserDefaults.standard
    private var favs: Set<String>
    private var last: [String: Double]
    private var mins: [String: Double]
    private init() {
        favs = Set(d.stringArray(forKey: "favs") ?? [])
        last = (d.dictionary(forKey: "lastPlayed") as? [String: Double]) ?? [:]
        mins = (d.dictionary(forKey: "minutes") as? [String: Double]) ?? [:]
    }
    func isFavorite(_ id: String) -> Bool { favs.contains(id) }
    func toggleFavorite(_ id: String) { if favs.contains(id) { favs.remove(id) } else { favs.insert(id) }; d.set(Array(favs), forKey: "favs") }
    func lastPlayed(_ id: String) -> Double { last[id] ?? 0 }
    func minutes(_ id: String) -> Int { Int(mins[id] ?? 0) }
    func started(_ id: String) { last[id] = Date().timeIntervalSince1970; d.set(last, forKey: "lastPlayed") }
    func addPlay(_ id: String, seconds: Double) { mins[id] = (mins[id] ?? 0) + seconds / 60; d.set(mins, forKey: "minutes") }
}

/// the same colours ArmPlay on Android gives each console's card when a game has no picture
func systemColor(_ id: String) -> UInt32 {
    switch id {
    case "gc": return 0xFF5B3FA8
    case "wii", "wiiu": return 0xFF2E8BC9
    case "3ds", "ds": return 0xFFB8323A
    case "gba": return 0xFF4B3C9E
    case "gbc", "gb": return 0xFF6E9A3B
    case "nes", "snes": return 0xFF8A8A92
    case "n64": return 0xFF2E7D4F
    case "psx", "ps2", "ps3": return 0xFF2D4FA6
    case "psp", "vita": return 0xFF2F3E8C
    default: return 0xFF444A55
    }
}

func argb(_ v: UInt32) -> UIColor {
    UIColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: CGFloat((v >> 24) & 255) / 255)
}
func darken(_ v: UInt32, _ f: CGFloat) -> UIColor {
    UIColor(red: CGFloat((v >> 16) & 255) / 255 * f, green: CGFloat((v >> 8) & 255) / 255 * f, blue: CGFloat(v & 255) / 255 * f, alpha: 1)
}

func playTimeText(_ m: Int) -> String { m >= 60 ? "\(m / 60) h \(m % 60) m played" : "\(m) m played" }
func agoText(_ t: Double) -> String {
    if t <= 0 { return "Never played" }
    let m = Int((Date().timeIntervalSince1970 - t) / 60)
    switch m {
    case ..<2: return "Just now"
    case ..<60: return "\(m) minutes ago"
    case ..<120: return "1 hour ago"
    case ..<1440: return "\(m / 60) hours ago"
    case ..<2880: return "Yesterday"
    case ..<43200: return "\(m / 1440) days ago"
    case ..<86400: return "1 month ago"
    case ..<525600: return "\(m / 43200) months ago"
    default: return "Over a year ago"
    }
}
