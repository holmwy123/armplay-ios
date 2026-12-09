import Foundation
import GameController
import CoreHaptics

/// Rumble for games: a connected controller buzzes if it can; with none, the phone itself does.
final class Rumble {
    static let shared = Rumble()
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "rumble") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "rumble"); if !newValue { shared.stop() } }
    }
    private let q = DispatchQueue(label: "armplay.rumble")
    private var engines: [CHHapticEngine] = []
    private var players: [CHHapticAdvancedPatternPlayer] = []
    private var strong: UInt16 = 0, light: UInt16 = 0
    private var active = false

    /// called when a game starts: finds the controller's (or the phone's) haptic engine
    func prepare() {
        q.async {
            self.teardown()
            var made: [CHHapticEngine] = []
            if let h = GCController.controllers().first(where: { $0.haptics != nil })?.haptics, let e = h.createEngine(withLocality: .default) { made.append(e) }
            else if CHHapticEngine.capabilitiesForHardware().supportsHaptics, let e = try? CHHapticEngine() { made.append(e) }
            for e in made { e.isAutoShutdownEnabled = false; e.resetHandler = { [weak self] in self?.q.async { self?.active = false; try? e.start() } }; try? e.start() }
            self.engines = made
        }
    }

    /// libretro's retro_set_rumble_state: effect 0 = strong motor, 1 = weak motor, strength 0...65535
    func set(effect: UInt32, strength: UInt16) {
        q.async {
            if effect == 0 { self.strong = strength } else { self.light = strength }
            self.apply()
        }
    }

    private func apply() {
        let level = Float(max(strong, light)) / 65535
        guard Rumble.enabled, level > 0.01, !engines.isEmpty else { stopPlayers(); return }
        if !active {
            players = engines.compactMap { e in
                let ev = CHHapticEvent(eventType: .hapticContinuous, parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)], relativeTime: 0, duration: 30)
                guard let pat = try? CHHapticPattern(events: [ev], parameters: []), let p = try? e.makeAdvancedPlayer(with: pat) else { return nil }
                p.completionHandler = { [weak self] _ in self?.q.async { self?.active = false } }
                try? p.start(atTime: CHHapticTimeImmediate)
                return p
            }
            active = !players.isEmpty
        }
        for p in players { try? p.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: level, relativeTime: 0)], atTime: CHHapticTimeImmediate) }
    }

    private func stopPlayers() {
        for p in players { try? p.stop(atTime: CHHapticTimeImmediate) }
        players = []; active = false
    }
    private func teardown() { stopPlayers(); engines.forEach { $0.stop() }; engines = []; strong = 0; light = 0 }
    func stop() { q.async { self.teardown() } }
}
