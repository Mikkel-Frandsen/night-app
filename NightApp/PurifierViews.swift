import SwiftUI

struct PurifierView: View {
    @Binding var purifier: SavedPurifier
    let control: PhilipsPurifier

    @Environment(Preferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @State private var isRunning = false
    @State private var result: String?

    var body: some View {
        Form {
            Section("At bedtime") {
                Picker("At bedtime", selection: $purifier.action) {
                    ForEach(SavedPurifier.Action.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Button("Try It Now", action: test).disabled(isRunning)
            } footer: {
                Text(isRunning ? "Working…" : result ?? "")
            }
            Section {
                Button("Remove and Sign Out", role: .destructive) {
                    dismiss()
                    control.account.signOut()
                    preferences.purifier = nil
                }
            }
        }
        .navigationTitle(purifier.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() {
        isRunning = true
        Task {
            do { result = try await control.apply(purifier) } catch { result = error.localizedDescription }
            isRunning = false
        }
    }
}

struct AddPurifierView: View {
    let control: PhilipsPurifier

    @Environment(Preferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var token: String?
    @State private var found: [FoundPurifier] = []
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if !found.isEmpty {
                    Section("Choose a purifier") {
                        ForEach(found) { purifier in Button(purifier.name) { save(purifier) } }
                    }
                } else {
                    signIn
                }
            }
            .disabled(isWorking)
            .overlay { if isWorking { ProgressView() } }
            .navigationTitle("Add Purifier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private var signIn: some View {
        Section {
            TextField("Email", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(token == nil ? "Email Me a Code" : "Send a New Code") {
                run { token = try await control.account.sendCode(to: address) }
            }
            .disabled(address.isEmpty)
        } header: {
            Text("Philips account")
        } footer: {
            Text("""
            Use the email from Philips' app, where the purifier has to be set up already. Night controls it \
            through Philips' cloud, so it needs internet. The sign-in stays in this iPhone's Keychain.
            """)
        }
        if let token {
            Section("Code from the email") {
                TextField("Code", text: $code)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                Button("Sign In") {
                    run {
                        found = try await control.account.signIn(
                            email: address, code: code.trimmingCharacters(in: .whitespaces), token: token)
                        if found.count == 1 { save(found[0]) }
                    }
                }
                .disabled(code.isEmpty)
            }
        }
    }

    private var address: String { email.trimmingCharacters(in: .whitespaces) }

    private func save(_ purifier: FoundPurifier) {
        preferences.purifier = SavedPurifier(id: purifier.id, name: purifier.name)
        dismiss()
    }

    private func run(_ work: @escaping () async throws -> Void) {
        isWorking = true
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
            isWorking = false
        }
    }
}
