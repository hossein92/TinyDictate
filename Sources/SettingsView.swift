import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

// MARK: Preferences

enum Prefs {
    static let language = "language"            // "auto" or a code
    static let paste = "pasteAutomatically"
    static let restoreClipboard = "restoreClipboard"
    static let livePreview = "livePreview"
    static let lastLanguage = "lastLanguage"
    static let autoStop = "autoStop"
    static let silenceSeconds = "silenceSeconds"

    static func register() {
        UserDefaults.standard.register(defaults: [
            language: "auto", paste: true, restoreClipboard: true, livePreview: true,
            autoStop: true, silenceSeconds: 2.0,
        ])
    }

    static func variant(for base: String, default d: String) -> String {
        UserDefaults.standard.string(forKey: "variant.\(base)") ?? d
    }

    static func setVariant(_ code: String, for base: String) {
        UserDefaults.standard.set(code, forKey: "variant.\(base)")
    }
}

// MARK: Names

enum LangNames {
    private static let custom: [String: String] = [
        "Hans": "Simplified", "Hant": "Traditional", "Hira": "Hiragana", "Kana": "Katakana",
        "Latn": "Latin", "Cyrl": "Cyrillic", "Deva": "Devanagari",
    ]

    static func base(_ code: String) -> String {
        let b = baseCode(code)
        return Locale.current.localizedString(forLanguageCode: b)?.capitalized(with: Locale.current) ?? b
    }

    static func variant(_ code: String) -> String? {
        let parts = code.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let s = parts[1]
        if let c = custom[s] { return c }
        if s.count == 4, let n = Locale.current.localizedString(forScriptCode: s) { return n }
        if s.count == 2, s == s.uppercased(), let n = Locale.current.localizedString(forRegionCode: s) { return n }
        return s
    }

    static func full(_ code: String) -> String {
        if let v = variant(code) { return "\(base(code)) (\(v))" }
        return base(code)
    }
}

// MARK: Settings window

struct SettingsView: View {
    @ObservedObject var store = ModelStore.shared

    var body: some View {
        TabView {
            GeneralTab(store: store).tabItem { Label("General", systemImage: "gearshape") }
            LanguagesTab(store: store).tabItem { Label("Languages", systemImage: "globe") }
        }
        .frame(width: 600, height: 620)
        .task { await store.refreshCatalogIfNeeded() }
    }
}

struct GeneralTab: View {
    @ObservedObject var store: ModelStore
    @AppStorage(Prefs.language) private var language = "auto"
    @AppStorage(Prefs.paste) private var paste = true
    @AppStorage(Prefs.restoreClipboard) private var restoreClipboard = true
    @AppStorage(Prefs.livePreview) private var livePreview = true
    @AppStorage(Prefs.autoStop) private var autoStop = true
    @AppStorage(Prefs.silenceSeconds) private var silenceSeconds = 2.0
    @State private var micOK = false
    @State private var axOK = false
    @State private var loginOn = SMAppService.mainApp.status == .enabled
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var installedRows: [LanguageRow] {
        store.languageRows.filter { r in r.codes.contains { store.installedCodes.contains($0) } }
    }

    var body: some View {
        Form {
            Section("Shortcut") {
                HStack {
                    Image(systemName: "command").font(.title2).frame(width: 30)
                    VStack(alignment: .leading) {
                        Text("Double-tap ⌘ to start dictating")
                        Text("Double-tap ⌘ again to stop — the text is typed where your cursor is. Esc cancels.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Character") {
                CharacterPicker()
            }

            Section("Recognition") {
                if installedRows.isEmpty {
                    Label("No language downloaded yet — open the Languages tab.", systemImage: "arrow.down.circle")
                        .foregroundStyle(.orange)
                }
                Picker("Language", selection: $language) {
                    Text("Auto-detect (downloaded languages)").tag("auto")
                    Divider()
                    ForEach(installedRows) { r in
                        let code = Prefs.variant(for: r.base, default: r.codes[0])
                        Text(LangNames.full(code)).tag(code)
                    }
                }
                Toggle("Show live text while speaking", isOn: $livePreview)
                Toggle("Stop automatically when I stop talking", isOn: $autoStop)
                Picker("Stop after silence of", selection: $silenceSeconds) {
                    Text("1 second").tag(1.0)
                    Text("1.5 seconds").tag(1.5)
                    Text("2 seconds").tag(2.0)
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                }
                .disabled(!autoStop)
            }

            Section("Output") {
                Toggle("Type the text into the active app", isOn: $paste)
                Toggle("Restore the clipboard afterwards", isOn: $restoreClipboard).disabled(!paste)
                Text("If this is off, the text is only copied to the clipboard.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Permissions") {
                permissionRow("Microphone", ok: micOK) {
                    AudioRecorder.requestPermission { _ in refresh() }
                    if AVCaptureDevice.authorizationStatus(for: .audio) == .denied {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    }
                }
                permissionRow("Accessibility (hotkey & typing)", ok: axOK) {
                    TextInserter.askForAccessibility()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
            }

            Section {
                Toggle("Open at login", isOn: $loginOn)
                    .onChange(of: loginOn) { on in
                        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                        catch { loginOn = SMAppService.mainApp.status == .enabled }
                    }
                Text("Everything runs on this Mac. Only the model files are downloaded from Hugging Face.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
    }

    private func refresh() {
        micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        axOK = TextInserter.isTrusted
    }

    private func permissionRow(_ title: String, ok: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? .green : .red)
            Text(title)
            Spacer()
            if !ok { Button("Grant…", action: action) }
        }
    }
}

struct LanguagesTab: View {
    @ObservedObject var store: ModelStore
    @State private var search = ""

    private var rows: [LanguageRow] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return store.languageRows }
        return store.languageRows.filter { r in
            r.codes.contains { LangNames.full($0).lowercased().contains(q) || $0.lowercased().contains(q) }
        }
    }

    private var helpersReady: Bool {
        HelperModel.allCases.allSatisfy { h in store.helperEntry(h).map(store.isInstalled) ?? true }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search languages", text: $search).textFieldStyle(.plain)
                Spacer()
                if store.isRefreshing { ProgressView().controlSize(.small) }
                Button { Task { await store.refreshCatalog() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Check for new and updated models")
            }
            .padding(10)

            if let err = store.lastError {
                Text(err).font(.caption).foregroundStyle(.red).padding(.horizontal, 10).padding(.bottom, 6)
            }

            if store.entries.isEmpty && !store.isRefreshing {
                Spacer()
                Text("The model list isn't loaded yet.").foregroundStyle(.secondary)
                Button("Load list") { Task { await store.refreshCatalog() } }
                Spacer()
            } else {
                List(rows) { row in LanguageRowView(store: store, row: row) }
                    .listStyle(.inset)
            }

            Divider()
            HStack {
                Image(systemName: helpersReady ? "checkmark.seal.fill" : "shippingbox")
                    .foregroundStyle(helpersReady ? .green : .secondary)
                Text(helpersReady ? "Helper models ready (voice detection, language ID, paragraphs)"
                                  : "Helper models (~7 MB) download with your first language")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("tinyasr v\(store.libVersion)").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(10)
        }
    }
}

struct LanguageRowView: View {
    @ObservedObject var store: ModelStore
    let row: LanguageRow
    @State private var variant = ""

    private var code: String { variant.isEmpty ? Prefs.variant(for: row.base, default: row.codes[0]) : variant }
    private var entry: ModelEntry? { store.entry(for: code) }

    /// Other languages in the same file ("downloading ru also brings en and uk").
    private var sharedWith: [String] {
        guard let e = entry else { return [] }
        var seen = Set<String>()
        return e.languages.map(baseCode).filter { $0 != row.base && seen.insert($0).inserted }.map(LangNames.base)
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(LangNames.base(code)).font(.body)
                    if row.codes.count > 1 {
                        Menu(LangNames.variant(code) ?? "Default") {
                            ForEach(row.codes, id: \.self) { c in
                                Button(LangNames.variant(c) ?? LangNames.base(c)) {
                                    Prefs.setVariant(c, for: row.base)
                                    variant = c
                                }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .font(.caption)
                    }
                }
                if !sharedWith.isEmpty {
                    Text("Same model: " + sharedWith.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if let e = entry { status(e) }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private func status(_ e: ModelEntry) -> some View {
        if let p = store.progress[e.fileName] {
            ProgressView(value: p).frame(width: 90)
            Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).frame(width: 34, alignment: .trailing)
        } else if store.isInstalled(e) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Button(role: .destructive) { store.delete(e) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Delete \(e.fileName)")
        } else if store.localPath(for: e) != nil {
            Button("Update") { Task { await store.download(e) } }
        } else {
            Button { Task { await store.download(e) } } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
    }
}

/// Tiles to pick the character shown in the menu bar and the dictation window.
struct CharacterPicker: View {
    @AppStorage("character") private var picked = AvatarCharacter.mochi.rawValue

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
            ForEach(AvatarCharacter.allCases) { c in
                let selected = c.rawValue == picked
                Button { picked = c.rawValue } label: {
                    VStack(spacing: 4) {
                        Group {
                            if selected {
                                AnimatedAvatar(mood: .idle, level: 0, character: c)
                            } else {
                                AvatarCanvas(pose: AvatarPose(), character: c)
                            }
                        }
                        .frame(width: 52, height: 52)
                        Text(c.name).font(.system(size: 11, weight: selected ? .semibold : .regular))
                        Text(c.subtitle).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10)
                        .fill(selected ? Color.accentColor.opacity(0.15) : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 2 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(c.subtitle)
            }
        }
        .padding(.vertical, 4)
    }
}
