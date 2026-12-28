import SwiftUI

struct BedtimeView: View {
    let volume: SpeakerVolume
    let purifier: PhilipsPurifier?

    @Environment(Preferences.self) private var preferences
    @Environment(Bedtime.self) private var bedtime
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 40) {
                    button
                    if bedtime.steps.isEmpty {
                        Text(summary)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        StepList(steps: bedtime.steps)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .background {
                LinearGradient(colors: [.nightTop, .nightBottom], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            .background { SpeakerVolumeHost(volume: volume).frame(width: 1, height: 1) }
            .toolbar {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
            .sheet(isPresented: $showsSettings) { SettingsView(volume: volume, purifier: purifier) }
        }
        .sensoryFeedback(trigger: bedtime.isRunning) { _, isRunning in
            isRunning ? .impact : (bedtime.hasFailure ? .error : .success)
        }
        #if DEBUG
        .onAppear { showsSettings = Demo.current?.showsSettings ?? false }
        #endif
    }

    private var button: some View {
        Button {
            Task { await bedtime.run(preferences) }
        } label: {
            VStack(spacing: 12) {
                Image(systemName: "moon.fill")
                    .font(.system(size: 64))
                    .symbolEffect(.pulse, isActive: bedtime.isRunning)
                Text("Bedtime")
                    .font(.title.bold())
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            .foregroundStyle(.black.opacity(0.85))
            .padding(24)
            .frame(width: 240, height: 240)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(.moon).interactive(), in: .circle)
        .disabled(bedtime.isRunning)
        .accessibilityHint(summary)
    }

    private var summary: String {
        var parts = ["Volume to \(preferences.volume.percent)"]
        switch preferences.lights.count {
        case 0: break
        case 1: parts.append(preferences.lights[0].name)
        case let count: parts.append("\(count) lights")
        }
        if purifier != nil, let name = preferences.purifier?.name { parts.append(name) }
        let summary = parts.formatted(.list(type: .and))
        return preferences.lights.isEmpty ? "\(summary). Add your lights in Settings." : summary
    }
}

private struct StepList: View {
    let steps: [Bedtime.Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: icon(step))
                        .foregroundStyle(step.failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.name).font(.headline)
                        switch step.outcome {
                        case .running: Text("Working…").foregroundStyle(.secondary)
                        case .done(let text): Text(text).foregroundStyle(.secondary)
                        case .failed(let text): Text(text)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(20)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 24))
    }

    private func icon(_ step: Bedtime.Step) -> String {
        if step.failed { return "exclamationmark.triangle.fill" }
        return switch step.kind {
        case .volume: "speaker.wave.1.fill"
        case .light: "lightbulb.fill"
        case .purifier: "fan.fill"
        }
    }
}

extension Color {
    /// Warm, because blue light is the last thing you want at bedtime.
    static let moon = Color(red: 1, green: 0.72, blue: 0.42)
    static let nightTop = Color(red: 0.04, green: 0.05, blue: 0.14)
    static let nightBottom = Color(red: 0.13, green: 0.10, blue: 0.27)
}
