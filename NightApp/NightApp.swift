import SwiftUI

@main
struct NightApp: App {
    @State private var preferences: Preferences
    @State private var bedtime: Bedtime
    @State private var hue: HueBluetooth
    private let volume: SpeakerVolume
    /// Missing when the app was built without the `PHILIPS_IDS` secret.
    private let purifier = PhilipsIDs.current.map(PhilipsPurifier.init)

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
        _bedtime = State(initialValue: Bedtime(volume: volume, lights: hue, purifier: purifier, steps: steps))
    }

    var body: some Scene {
        WindowGroup {
            BedtimeView(volume: volume, purifier: purifier)
                .environment(preferences)
                .environment(bedtime)
                .environment(hue)
                .tint(.moon)
        }
    }
}
