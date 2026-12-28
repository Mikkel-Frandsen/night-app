import Foundation
import Testing
@testable import NightApp

@MainActor
struct BedtimeTests {
    private func preferences() -> Preferences {
        Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    @Test func volumeStillChangesWhenALightCannotBeReached() async {
        let volume = FakeVolume()
        let good = SavedLight(id: UUID(), name: "Good")
        let bad = SavedLight(id: UUID(), name: "Bad")
        let preferences = preferences()
        preferences.volume = 0.02
        preferences.lights = [bad, good]
        let bedtime = Bedtime(volume: volume, lights: FakeLights(unreachable: bad.id))

        await bedtime.run(preferences)

        #expect(volume.level == 0.02)
        #expect(bedtime.steps.map(\.failed) == [false, true, false])
        #expect(bedtime.steps[1].outcome == .failed(HueError.unreachable.localizedDescription))
        #expect(bedtime.hasFailure)
        #expect(!bedtime.isRunning)
    }

    @Test func settingsAreRemembered() {
        let suite = UserDefaults(suiteName: UUID().uuidString)!
        let light = SavedLight(id: UUID(), name: "Lamp", action: .dim, brightness: 0.25)
        let purifier = SavedPurifier(id: "1", name: "Purifier", action: .turbo)
        let first = Preferences(defaults: suite)
        first.volume = 0.015
        first.lights = [light]
        first.purifier = purifier

        let second = Preferences(defaults: suite)
        #expect(second.volume == 0.015)
        #expect(second.lights == [light])
        #expect(second.purifier == purifier)
    }

    /// The same bytes as HueBLE's set_effect(power=True, brightness=25).
    @Test func dimmingAlsoTurnsTheLightOn() {
        #expect(Hue.onPacket(Hue.brightnessByte(0.1)) == [0x01, 0x01, 0x01, 0x02, 0x01, 0x19])
    }

    /// The first two are what an iPhone on iOS 26.1 reported.
    @Test(arguments: [(0, 0.015, true), (0.05, 0.03, true), (0.05, 0.05, true), (0.5, 0.03, false)]
        as [(Float, Double, Bool)])
    func acceptsTheRoundedVolumeThatIOSReports(reported: Float, level: Double, matches: Bool) {
        #expect(SpeakerVolume.matches(reported: reported, level) == matches)
    }

    @Test(arguments: [(0, 1), (0.01, 3), (0.5, 127), (1, 254), (2, 254)] as [(Double, UInt8)])
    func brightnessStaysInTheRangeTheBulbAccepts(level: Double, byte: UInt8) {
        #expect(Hue.brightnessByte(level) == byte)
    }
}

@MainActor
private final class FakeVolume: VolumeControl {
    var level: Double?
    func set(_ level: Double) async throws { self.level = level }
}

@MainActor
private struct FakeLights: LightControl {
    let unreachable: UUID
    func apply(_ light: SavedLight) async throws -> LightResult {
        if light.id == unreachable { throw HueError.unreachable }
        return .turnedOff
    }
}
