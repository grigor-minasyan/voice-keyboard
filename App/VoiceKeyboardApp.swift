import AVFAudio
import SwiftUI

@main
struct VoiceKeyboardApp: App {
    var body: some Scene {
        WindowGroup { SettingsView() }
    }
}

struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var key = ""
    @State private var hasKey = false
    @State private var notice = ""
    @State private var permission = AVAudioApplication.shared.recordPermission
    @State private var favorites = Storage.favorites
    @State private var selectedLanguage = Storage.selected
    @State private var picking = false
    @State private var rows: [Usage] = []
    @State private var usageError: String?
    @State private var transcript = ""
    @StateObject private var test = Dictation()

    var body: some View {
        NavigationStack {
            List {
                Section("OpenAI key") {
                    SecureField(hasKey ? "Enter a replacement key" : "Enter your API key", text: $key)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button(hasKey ? "Replace saved key" : "Save key") {
                        changeCredential {
                            try Credential.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if hasKey {
                        Button("Delete saved key", role: .destructive) { changeCredential { try Credential.delete() } }
                    }
                    if !notice.isEmpty { Text(notice).font(.footnote) }
                }
                Section("Keyboard setup") {
                    if permission == .undetermined {
                        Button("Allow microphone access") {
                            AVAudioApplication.requestRecordPermission { _ in
                                Task { @MainActor in permission = AVAudioApplication.shared.recordPermission }
                            }
                        }
                    } else {
                        LabeledContent("Microphone", value: permission == .granted ? "Allowed" : "Denied")
                    }
                    Button("Open iPhone settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Text("Add Voice Keyboard under General → Keyboard → Keyboards and turn on Allow Full Access. Then tap the keyboard’s microphone to dictate into any app without opening Voice Keyboard.")
                        .font(.footnote)
                }

                Section {
                    Picker("Dictation language", selection: $selectedLanguage) {
                        Text("Auto").tag(nil as String?)
                        ForEach(favorites, id: \.self) { code in Text(Storage.languageName(code)).tag(Optional(code)) }
                    }
                    .onChange(of: selectedLanguage) { _, code in Storage.selected = code }
                    ForEach(favorites, id: \.self) { Text(Storage.languageName($0)) }
                        .onDelete { indices in
                            favorites.remove(atOffsets: indices)
                            Storage.favorites = favorites
                            selectedLanguage = Storage.selected
                        }
                        .onMove { source, target in
                            favorites.move(fromOffsets: source, toOffset: target)
                            Storage.favorites = favorites
                        }
                    Button("Add language") { picking = true }
                } header: {
                    Text("OpenAI languages")
                } footer: {
                    Text("Auto detects the language. Favorites appear beside Auto on the keyboard. Use Edit to reorder them.")
                }

                Section("Usage") {
                    if let usageError {
                        Text(usageError)
                    } else {
                        usageLine("Today", since: Calendar.current.startOfDay(for: Date()))
                        usageLine("This week", since: Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start)
                        usageLine("All time", since: nil)
                        Text("Estimated USD for completed dictations. An asterisk marks totals that include locally measured duration.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section("Microphone test") {
                    Button(test.phase == .recording ? "Done" : "Dictate a test phrase") {
                        if test.phase == .recording {
                            test.finish()
                        } else {
                            transcript = ""
                            test.insert = { text in transcript = text }
                            test.start(language: Storage.selected)
                        }
                    }
                    .disabled(permission != .granted || !hasKey || (test.phase != .idle && test.phase != .recording))
                    if test.phase != .idle { Button("Cancel") { test.cancel() } }
                    if !test.message.isEmpty { Text(test.message) }
                    if !transcript.isEmpty { Text(transcript) }
                }
            }
            .navigationTitle("Voice Keyboard")
            .toolbar { EditButton() }
            .sheet(isPresented: $picking) {
                LanguagePicker(favorites: favorites) { code in
                    if !favorites.contains(code) { favorites.append(code) }
                    Storage.favorites = favorites
                    picking = false
                }
            }
            .onAppear { refresh() }
            .onChange(of: test.phase) { _, phase in if phase == .idle { refreshUsage() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refresh() }
                if phase == .background {
                    test.cancel()
                    transcript = ""
                    key = ""
                }
            }
        }
    }

    private func usageLine(_ title: String, since: Date?) -> some View {
        let entries = rows.filter { $0.date >= (since ?? .distantPast) }
        let minutes = entries.reduce(0) { $0 + $1.seconds } / 60
        let cost = entries.reduce(0) { $0 + $1.dollars }
        let marker = entries.contains(where: \.estimatedDuration) ? "*" : ""
        let counts = entries.compactMap(\.tokens)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: cost.formatted(.currency(code: "USD").precision(.fractionLength(4))))
            Text("\(entries.count) dictations · \(minutes, specifier: "%.2f") min\(marker)")
                .font(.footnote).foregroundStyle(.secondary)
            if !counts.isEmpty {
                Text("\(counts.reduce(0, +)) reported tokens").font(.footnote)
            }
        }
    }

    private func changeCredential(_ change: () throws -> Void) {
        do {
            try change()
            key = ""
            hasKey = try Credential.read() != nil
            notice = hasKey ? "Key saved on this iPhone." : "Key deleted."
        } catch { notice = error.localizedDescription }
    }

    private func refresh() {
        permission = AVAudioApplication.shared.recordPermission
        do { hasKey = try Credential.read() != nil } catch { notice = error.localizedDescription }
        favorites = Storage.favorites
        selectedLanguage = Storage.selected
        refreshUsage()
    }

    private func refreshUsage() {
        do {
            rows = try Usage.all()
            usageError = nil
        } catch { usageError = "Could not load usage. " + error.localizedDescription }
    }
}

private struct LanguagePicker: View {
    @Environment(\.dismiss) var dismiss
    @State var search = ""
    let favorites: [String]
    let select: (String) -> Void

    var body: some View {
        let codes = Locale.LanguageCode.isoLanguageCodes.map(\.identifier)
            .filter { code in
                code.count == 2 && !favorites.contains(code) &&
                (search.isEmpty || Storage.languageName(code).localizedCaseInsensitiveContains(search) ||
                    code.localizedCaseInsensitiveContains(search))
            }
            .sorted { Storage.languageName($0).localizedStandardCompare(Storage.languageName($1)) == .orderedAscending }
        NavigationStack {
            List(codes, id: \.self) { code in
                Button(Storage.languageName(code)) { select(code) }
            }
            .searchable(text: $search)
            .navigationTitle("Add language")
            .toolbar { Button("Close") { dismiss() } }
        }
    }
}
