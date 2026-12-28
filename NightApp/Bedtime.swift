import UIKit

protocol VolumeControl {
    func set(_ level: Double) async throws
}

protocol LightControl {
    func apply(_ light: SavedLight) async throws -> LightResult
}

protocol PurifierControl {
    /// Returns what the purifier is doing now, such as "Sleep".
    func apply(_ purifier: SavedPurifier) async throws -> String
}

enum LightResult: Equatable {
    case turnedOff, dimmed(Double)

    var text: String {
        switch self {
        case .turnedOff: "Off"
        case .dimmed(let level): "Dimmed to \(level.percent)"
        }
    }
}

/// Runs everything the Bedtime button does and keeps the outcome of each part.
@Observable
final class Bedtime {
    struct Step: Identifiable {
        enum Kind { case volume, light, purifier }
        enum Outcome: Equatable { case running, done(String), failed(String) }

        let id: String
        let kind: Kind
        let name: String
        var outcome = Outcome.running

        var failed: Bool { if case .failed = outcome { true } else { false } }
    }

    private(set) var steps: [Step] = []
    private(set) var isRunning = false
    var hasFailure: Bool { steps.contains(where: \.failed) }

    @ObservationIgnored private let volume: VolumeControl
    @ObservationIgnored private let lights: LightControl
    @ObservationIgnored private let purifier: PurifierControl?

    init(volume: VolumeControl, lights: LightControl, purifier: PurifierControl? = nil, steps: [Step] = []) {
        self.volume = volume
        self.lights = lights
        self.purifier = purifier
        self.steps = steps
    }

    func run(_ preferences: Preferences) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        // Lets the lights finish if the iPhone is locked right after the tap.
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }

        let level = preferences.volume
        let chosen = preferences.lights
        let savedPurifier = purifier == nil ? nil : preferences.purifier
        steps = [Step(id: "volume", kind: .volume, name: "Volume")]
            + chosen.map { Step(id: $0.id.uuidString, kind: .light, name: $0.name) }
            + (savedPurifier.map { [Step(id: "purifier", kind: .purifier, name: $0.name)] } ?? [])

        // All at once, so something that can't be reached never holds up the volume.
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.perform("volume") {
                try await self.volume.set(level)
                return level.percent
            } }
            if let purifier, let savedPurifier {
                group.addTask { await self.perform("purifier") { try await purifier.apply(savedPurifier) } }
            }
            for light in chosen {
                group.addTask { await self.perform(light.id.uuidString) {
                    try await self.lights.apply(light).text
                } }
            }
        }
    }

    private func perform(_ id: String, _ work: () async throws -> String) async {
        let outcome: Step.Outcome
        do { outcome = .done(try await work()) } catch { outcome = .failed(error.localizedDescription) }
        if let index = steps.firstIndex(where: { $0.id == id }) { steps[index].outcome = outcome }
    }
}
