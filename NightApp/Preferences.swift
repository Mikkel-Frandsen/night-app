import Foundation

/// A bulb the user added, and what Bedtime does to it.
struct SavedLight: Codable, Identifiable, Hashable {
    enum Action: String, Codable, CaseIterable {
        case turnOff, dim
    }

    /// The identifier iOS gave the bulb. It changes if the bulb is factory reset.
    let id: UUID
    var name: String
    var action = Action.turnOff
    /// 0.01...1, used when `action` is `.dim`.
    var brightness = 0.1
}

@Observable
final class Preferences {
    /// The iPhone's lowest button step is 6.25%, so the range is small and the steps are fine.
    static let volumeRange = 0.005...0.25
    static let volumeStep = 0.005

    var volume: Double { didSet { defaults.set(volume, forKey: "volume") } }
    var lights: [SavedLight] {
        didSet { defaults.set(try? JSONEncoder().encode(lights), forKey: "lights") }
    }

    var purifier: SavedPurifier? {
        didSet { defaults.set(purifier.flatMap { try? JSONEncoder().encode($0) }, forKey: "purifier") }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.object(forKey: "volume") as? Double ?? 0.03
        volume = min(max(saved, Self.volumeRange.lowerBound), Self.volumeRange.upperBound)
        lights = defaults.data(forKey: "lights")
            .flatMap { try? JSONDecoder().decode([SavedLight].self, from: $0) } ?? []
        purifier = defaults.data(forKey: "purifier").flatMap { try? JSONDecoder().decode(SavedPurifier.self, from: $0) }
    }
}

extension Double {
    /// "3.5%" or "3%"
    var percent: String {
        formatted(.percent.precision(.fractionLength(0...1)))
    }
}
