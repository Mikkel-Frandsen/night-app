import AVFoundation
import MediaPlayer
import SwiftUI

enum VolumeError: LocalizedError, Equatable {
    case otherOutput(String)
    case noSlider
    case unchanged(Double)

    var errorDescription: String? {
        switch self {
        case .otherOutput(let name):
            "Sound is set to play on \(name). Switch it to iPhone in Control Center, then try again."
        case .noSlider:
            "iOS didn't give Night a volume control. Close the app, open it and try again."
        case .unchanged(let actual):
            "iOS kept the volume at \(actual.percent)."
        }
    }
}

/// Sets the system volume.
///
/// iOS has no API for this, so it moves the slider inside Apple's `MPVolumeView`. That only works
/// while the view is in a window, which `SpeakerVolumeHost` takes care of.
final class SpeakerVolume: VolumeControl {
    fileprivate let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))

    func set(_ level: Double) async throws {
        let session = AVAudioSession.sharedInstance()
        // Mixing keeps a story in another app playing. The session has to be active for
        // `outputVolume` to be up to date.
        try session.setCategory(.playback, options: .mixWithOthers)
        try session.setActive(true)

        // Volume is stored per output, so with headphones connected this would change theirs.
        if let output = session.currentRoute.outputs.first, output.portType != .builtInSpeaker {
            throw VolumeError.otherOutput(output.portName)
        }

        // The slider appears a moment after the view does and can ignore the first change, so the
        // level is set a few times before it's checked.
        var actual: Double?
        for attempt in 1...10 {
            let slider = view.subviews.lazy.compactMap { $0 as? UISlider }.first
            slider?.setValue(Float(level), animated: false)
            slider?.sendActions(for: .valueChanged)
            try await Task.sleep(for: .milliseconds(150))
            guard slider != nil else { continue }
            actual = Double(session.outputVolume)
            if attempt >= 3, Self.matches(reported: session.outputVolume, level) { return }
        }
        throw actual.map(VolumeError.unchanged) ?? VolumeError.noSlider
    }

    /// iOS reports the level to apps rounded to the nearest 5%, so a finer match can't be checked:
    /// https://developer.apple.com/forums/thread/756484
    static func matches(reported: Float, _ level: Double) -> Bool {
        abs(Double(reported) - level) < 0.026
    }
}

/// Keeps the volume view in the window without showing it. This also hides the system volume HUD.
struct SpeakerVolumeHost: UIViewRepresentable {
    let volume: SpeakerVolume

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        container.accessibilityElementsHidden = true
        volume.view.alpha = 0.01
        container.addSubview(volume.view)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
