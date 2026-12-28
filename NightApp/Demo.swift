#if DEBUG
import Foundation

/// Fixed content for screenshots, because the simulator has no Bluetooth or real speaker.
/// Start the app with `-demo done`, `-demo error` or `-demo settings`. Not part of the .ipa.
struct Demo {
    let preferences: Preferences
    let steps: [Bedtime.Step]
    let showsSettings: Bool

    static let current: Demo? = UserDefaults.standard.string(forKey: "demo").map { screen in
        let preferences = Preferences(defaults: UserDefaults(suiteName: "demo")!)
        preferences.volume = 0.03
        preferences.lights = [
            SavedLight(id: UUID(), name: "Bedroom lamp"),
            SavedLight(id: UUID(), name: "Reading light", action: .dim, brightness: 0.1),
        ]
        let reading: Bedtime.Step.Outcome = screen == "error"
            ? .failed(HueError.unreachable.localizedDescription) : .done(LightResult.dimmed(0.1).text)
        let steps = [
            Bedtime.Step(id: "volume", kind: .volume, name: "Volume", outcome: .done(0.03.percent)),
            Bedtime.Step(id: "1", kind: .light, name: "Bedroom lamp", outcome: .done(LightResult.turnedOff.text)),
            Bedtime.Step(id: "2", kind: .light, name: "Reading light", outcome: reading),
        ]
        return Demo(preferences: preferences, steps: screen == "settings" ? [] : steps,
                    showsSettings: screen == "settings")
    }
}
#endif
