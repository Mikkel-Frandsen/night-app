import SwiftUI

struct SettingsView: View {
    let volume: SpeakerVolume
    let purifier: PhilipsPurifier?

    @Environment(Preferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @State private var volumeError: String?
    @State private var addsLight = false
    @State private var addsPurifier = false

    var body: some View {
        @Bindable var preferences = preferences
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Bedtime volume", value: preferences.volume.percent)
                    Slider(value: $preferences.volume, in: Preferences.volumeRange, step: Preferences.volumeStep) {
                        Text("Bedtime volume")
                    } minimumValueLabel: {
                        Image(systemName: "speaker.fill")
                    } maximumValueLabel: {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                    Button("Set This Volume Now", action: tryVolume)
                } header: {
                    Text("Volume")
                } footer: {
                    if let volumeError {
                        Text(volumeError).foregroundStyle(.orange)
                    } else {
                        Text("For the iPhone's own speaker. The lowest step on the volume buttons is about 6%.")
                    }
                }

                Section {
                    ForEach($preferences.lights) { $light in
                        NavigationLink {
                            LightView(light: $light)
                        } label: {
                            LabeledContent(light.name, value: light.action == .turnOff
                                ? "Turn off" : "Dim to \(light.brightness.percent)")
                        }
                    }
                    .onDelete { preferences.lights.remove(atOffsets: $0) }
                    Button("Add Light", systemImage: "plus") { addsLight = true }
                } header: {
                    Text("Hue lights")
                } footer: {
                    Text("Dimming also turns on a light that is off.")
                }

                if let purifier {
                    Section("Air purifier") {
                        if let saved = preferences.purifier {
                            NavigationLink {
                                PurifierView(purifier: Binding { preferences.purifier ?? saved } set: {
                                    preferences.purifier = $0
                                }, control: purifier)
                            } label: {
                                LabeledContent(saved.name, value: saved.action.title)
                            }
                        } else {
                            Button("Add Purifier", systemImage: "plus") { addsPurifier = true }
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .sheet(isPresented: $addsLight) { AddLightView() }
            .sheet(isPresented: $addsPurifier) {
                if let purifier { AddPurifierView(control: purifier) }
            }
        }
    }

    private func tryVolume() {
        Task {
            do {
                try await volume.set(preferences.volume)
                volumeError = nil
            } catch {
                volumeError = error.localizedDescription
            }
        }
    }
}

struct LightView: View {
    @Binding var light: SavedLight

    @Environment(HueBluetooth.self) private var hue
    @State private var isRunning = false
    @State private var result: String?

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $light.name)
            }
            Section("At bedtime") {
                Picker("At bedtime", selection: $light.action) {
                    Text("Turn Off").tag(SavedLight.Action.turnOff)
                    Text("Dim").tag(SavedLight.Action.dim)
                }
                .pickerStyle(.segmented)
                if light.action == .dim {
                    LabeledContent("Brightness", value: light.brightness.percent)
                    Slider(value: $light.brightness, in: 0.01...1, step: 0.01) {
                        Text("Brightness")
                    } minimumValueLabel: {
                        Image(systemName: "sun.min")
                    } maximumValueLabel: {
                        Image(systemName: "sun.max")
                    }
                }
            }
            Section {
                Button("Try It Now") { run { try await hue.apply(light).text } }
                Button("Turn On") {
                    run {
                        try await hue.turnOn(light)
                        return "On"
                    }
                }
            } footer: {
                Text(isRunning ? "Working…" : result ?? "")
            }
            .disabled(isRunning)
        }
        .navigationTitle(light.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run(_ command: @escaping () async throws -> String) {
        isRunning = true
        Task {
            do { result = try await command() } catch { result = error.localizedDescription }
            isRunning = false
        }
    }
}

struct AddLightView: View {
    @Environment(HueBluetooth.self) private var hue
    @Environment(Preferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @State private var pairing: FoundLight?
    @State private var error: String?
    @State private var attempt = 0

    private var newLights: [FoundLight] {
        hue.found.filter { light in !preferences.lights.contains { $0.id == light.id } }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Button("Try Again") { attempt += 1 }
                    }
                }
                Section {
                    ForEach(newLights) { light in
                        Button { add(light) } label: {
                            HStack {
                                Label(light.name, systemImage: "lightbulb")
                                Spacer()
                                if pairing == light { ProgressView() }
                            }
                        }
                        .disabled(pairing != nil)
                    }
                    if newLights.isEmpty && error == nil {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Looking for lights…").foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Nearby")
                } footer: {
                    Text("""
                    Stand close to the light and switch it on. If you use the Hue app, first open its \
                    Settings > Voice Assistants, choose Amazon Alexa or Google Home, and tap Make Discoverable. \
                    When iPhone asks to pair, tap Pair.
                    """)
                }
            }
            .navigationTitle("Add Light")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .task(id: attempt) {
                error = nil
                do { try await hue.search() } catch is CancellationError {} catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    private func add(_ light: FoundLight) {
        pairing = light
        error = nil
        Task {
            do {
                preferences.lights.append(try await hue.pair(light))
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            pairing = nil
        }
    }
}
