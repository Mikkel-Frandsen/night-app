import SwiftUI

@main
struct NightApp: App {
    @State private var preferences: Preferences
    @State private var bedtime: Bedtime
    @State private var hue: HueBluetooth
    private let volume: SpeakerVolume

    init() {
        let volume = SpeakerVolume()
        let hue = HueBluetooth()
        var preferences = Preferences()
        var steps: [Bedtime.Step] = []
        #if DEBUG
        if let demo = Demo.current {
            preferences = demo.preferences
            steps = demo.steps
        }
        #endif
        self.volume = volume
        _hue = State(initialValue: hue)
        _preferences = State(initialValue: preferences)
        _bedtime = State(initialValue: Bedtime(volume: volume, lights: hue, steps: steps))
    }

    var body: some Scene {
        WindowGroup {
            BedtimeView(volume: volume)
                .environment(preferences)
                .environment(bedtime)
                .environment(hue)
                .preferredColorScheme(.dark)
        }
    }
}
