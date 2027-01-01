import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let hotkey = DoubleCommandMonitor()
    private let recorder = AudioRecorder()
    private let hud = HUDController()
    private var settingsWindow: NSWindow?
    private let store = ModelStore.shared
    private let engine = ASREngine.shared

    private enum State { case idle, recording, processing }
    private var state = State.idle { didSet { updateIcon() } }
    private var recordingLang = ""
    private var recordingStart = Date()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        hotkey.onDoubleTap = { [weak self] in self?.toggle() }
        hotkey.start()
        escape.onEscape = { [weak self] in self?.cancel() }

        if !TextInserter.isTrusted { TextInserter.askForAccessibility() }
        AudioRecorder.requestPermission { _ in }

        Task {
            await store.refreshCatalogIfNeeded()
            if store.installedCodes.isEmpty { openSettings() } else { preloadCurrent() }
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        switch state {
        case .idle:
            menu.addItem(item("Start Dictation   ⌘ ⌘", #selector(toggleFromMenu)))
        case .recording:
            menu.addItem(item("Stop & Insert   ⌘ ⌘", #selector(toggleFromMenu)))
            menu.addItem(item("Cancel", #selector(cancel)))
        case .processing:
            let i = NSMenuItem(title: "Transcribing…", action: nil, keyEquivalent: ""); i.isEnabled = false
            menu.addItem(i)
            menu.addItem(item("Cancel", #selector(cancel)))
        }
        menu.addItem(.separator())
        let lang = UserDefaults.standard.string(forKey: Prefs.language) ?? "auto"
        let li = NSMenuItem(title: "Language: " + (lang == "auto" ? "Auto-detect" : LangNames.full(lang)),
                            action: nil, keyEquivalent: "")
        li.isEnabled = false
        menu.addItem(li)
        if !TextInserter.isTrusted {
            menu.addItem(item("⚠︎ Grant Accessibility access…", #selector(grantAX)))
        }
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit TinyDictate", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func toggleFromMenu() { toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func grantAX() {
        TextInserter.askForAccessibility()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "TinyDictate Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private var iconTimer: Timer?
    private var lastIconKey = ""
    private var doneUntil = Date.distantPast

    /// Animates the character in the menu bar. Idle: a monochrome template that blinks now and then;
    /// recording: colored, ears moving with the voice; transcribing: eyes looking around.
    private func updateIcon() {
        if iconTimer == nil {
            iconTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.renderIcon() }
            }
        }
        renderIcon()
    }

    private func renderIcon() {
        guard let button = statusItem?.button else { return }
        let t = Date().timeIntervalSinceReferenceDate
        let pose: AvatarPose
        let palette: AvatarPalette
        switch state {
        case .idle where Date() < doneUntil:
            pose = AvatarPose(ears: 0.85, eyes: .happy, mouth: .smile); palette = .template
        case .idle:
            var p = AvatarPose()
            p.eyes = t.truncatingRemainder(dividingBy: 4.3) < 0.15 ? .closed : .open
            pose = p; palette = .template
        case .recording:
            var p = AvatarPose.animated(.listening, t: t, level: CGFloat(hud.model.level), look: .zero, moodStart: 0)
            p.hop = 0
            pose = p; palette = .color
        case .processing:
            var p = AvatarPose.animated(.thinking, t: t, level: 0, look: .zero, moodStart: 0)
            p.look.x = (p.look.x * 2).rounded() / 2   // fewer distinct frames
            pose = p; palette = .template
        }
        // Only redraw when the picture actually changes.
        let key = "\(AvatarCharacter.current.rawValue)|\(palette)|\(pose.eyes)|\(pose.mouth)|\(Int(pose.ears * 20))|\(Int(pose.earWiggle * 6))|\(pose.look.x)"
        guard key != lastIconKey else { return }
        lastIconKey = key
        let character = AvatarCharacter.current
        let img: NSImage?
        if character == .mochi {
            // Mochi keeps his own colors in the menu bar.
            let mochiState: BotState
            var eye: EyeShape? = nil
            switch state {
            case .idle where Date() < doneUntil: mochiState = .idle; eye = .happy
            case .idle: mochiState = .idle; eye = pose.eyes == .closed ? .closed : nil
            case .recording: mochiState = .idle; eye = pose.earWiggle > 0.2 ? .wide : .pill
            case .processing: mochiState = .thinking
            }
            img = MochiStillImage.image(state: mochiState, eye: eye, lookX: pose.look.x * 0.4, points: 22)
        } else {
            img = AvatarImage.image(pose, palette: palette, character: character, points: 20)
        }
        img?.accessibilityDescription = "TinyDictate"
        button.image = img
    }

    // MARK: Language

    /// The code to record in: the user's pick, or the last dictation's language for auto-detect.
    private func startLanguage() -> String? {
        let installed = store.installedCodes
        let pref = UserDefaults.standard.string(forKey: Prefs.language) ?? "auto"
        if pref != "auto", installed.contains(pref) { return pref }
        let candidates = autoCandidates()
        if let last = UserDefaults.standard.string(forKey: Prefs.lastLanguage), candidates.contains(last) { return last }
        return candidates.first
    }

    /// One code per downloaded base language (its saved variant), user's languages first.
    private func autoCandidates() -> [String] {
        let installed = Set(store.installedCodes)
        return store.languageRows.compactMap { r -> String? in
            let c = Prefs.variant(for: r.base, default: r.codes[0])
            return installed.contains(c) ? c : r.codes.first(where: installed.contains)
        }
    }

    private func paths(for code: String) -> ModelPaths? {
        guard let e = store.entry(for: code), let asr = store.localPath(for: e),
              let vad = store.helperPath(.vad) else { return nil }
        return ModelPaths(asr: asr, vad: vad, par: store.helperPath(.par))
    }

    private func preloadCurrent() {
        if let l = startLanguage(), let p = paths(for: l) { engine.preload(p) }
    }

    // MARK: Dictation

    func toggle() {
        switch state {
        case .idle: start()
        case .recording: finish()
        case .processing: break
        }
    }

    private func start() {
        guard let lang = startLanguage(), let p = paths(for: lang) else {
            showError("Download a language first (Settings → Languages).")
            openSettings()
            return
        }
        AudioRecorder.requestPermission { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.showError("Microphone access is off (System Settings → Privacy → Microphone).")
                return
            }
            self.beginRecording(lang: lang, paths: p)
        }
    }

    private func beginRecording(lang: String, paths p: ModelPaths) {
        recordingLang = lang
        let live = UserDefaults.standard.bool(forKey: Prefs.livePreview)
        hud.model.phase = .listening
        hud.model.text = ""
        hud.model.language = LangNames.full(lang)
        hud.show()

        // The live session always runs: its words are how we know the user is still speaking
        // (background noise makes no words, so it doesn't keep the recording open).
        let eng = engine
        DispatchQueue.global(qos: .userInitiated).async {
            do { try eng.startLive(p, lang: lang) } catch { NSLog("live session: \(error)") }
        }
        lastSpeechText = ""
        heardSpeech = false
        recorder.onChunk = { [weak self] samples in
            self?.engine.pushLive(samples) { text in
                DispatchQueue.main.async { self?.liveTextChanged(text, show: live) }
            }
        }
        recorder.onLevel = { [weak self] l in DispatchQueue.main.async { self?.hud.model.level = l } }

        do {
            try recorder.start()
            recordingStart = Date()
            lastSpeechAt = Date()
            state = .recording
            escape.start()
            silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkSilence() }
            }
        } catch {
            engine.cancelLive()
            showError(error.localizedDescription)
        }
    }

    // MARK: Silence & cancel

    private let escape = EscapeInterceptor()
    private var silenceTimer: Timer?
    private var lastSpeechAt = Date()
    private var lastSpeechText = ""
    private var heardSpeech = false
    /// Bumped on cancel so a transcription still running is thrown away.
    private var generation = 0

    private func liveTextChanged(_ text: String, show: Bool) {
        guard state == .recording else { return }
        if show { hud.model.text = text }
        // A pause makes the model append "..." to the open sentence: that's not new speech.
        let core = text.trimmingCharacters(in: CharacterSet(charactersIn: " .…\n"))
        if core != lastSpeechText, !core.isEmpty {
            lastSpeechText = core
            lastSpeechAt = Date()
            heardSpeech = true
        }
    }

    private func checkSilence() {
        guard state == .recording, UserDefaults.standard.bool(forKey: Prefs.autoStop) else { return }
        let silence = UserDefaults.standard.double(forKey: Prefs.silenceSeconds)
        let quiet = Date().timeIntervalSince(lastSpeechAt)
        if heardSpeech && quiet >= silence {
            finish()
        } else if !heardSpeech && quiet >= max(8, silence * 3) {
            // Nothing said at all: give up quietly.
            cancel()
        }
    }

    private func stopListening() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        escape.stop()
    }

    @objc private func cancel() {
        switch state {
        case .recording:
            stopListening()
            _ = recorder.stop()
            engine.cancelLive()
        case .processing:
            escape.stop()
            generation += 1
        case .idle:
            return
        }
        state = .idle
        hud.model.phase = .cancelled
        hud.model.text = ""
        hud.hide(after: 0.7)
    }

    private func finish() {
        stopListening()
        let samples = recorder.stop()
        engine.cancelLive()
        guard samples.count > 16000 / 3 else { state = .idle; hud.hide(); return }
        escape.start()   // Esc still cancels while transcribing
        let gen = generation

        state = .processing
        hud.model.phase = .processing
        hud.show()

        let pref = UserDefaults.standard.string(forKey: Prefs.language) ?? "auto"
        let candidates = autoCandidates()
        let fallback = recordingLang
        let lidPath = store.helperPath(.lid), vadPath = store.helperPath(.vad)
        var pathsByCode: [String: ModelPaths] = [:]
        for c in Set(candidates + [fallback]) { pathsByCode[c] = paths(for: c) }
        let eng = engine

        Task.detached(priority: .userInitiated) {
            var lang = fallback
            var sure = pref != "auto"
            if pref == "auto", candidates.count > 1, let lid = lidPath, let vad = vadPath,
               let (code, p) = eng.detect(samples, candidates: candidates, lidPath: lid, vadPath: vad) {
                // Thresholds from INTEGRATION.md: take the guess from 0.4, remember it only when sure.
                let match = candidates.first { normCode($0) == normCode(code) } ?? code
                if p >= 0.4 { lang = match }
                sure = p >= 0.6
            }
            let finalLang = lang, isSure = sure
            let paths: ModelPaths? = await MainActor.run { pathsByCode[finalLang] ?? self.paths(for: finalLang) }
            let result: Result<String, Error>
            if let paths {
                result = Result { try eng.transcribe(samples, paths, lang: finalLang) }
            } else {
                result = .failure(ASRError.load("no model for \(finalLang)"))
            }
            await MainActor.run {
                guard self.generation == gen else { return }   // cancelled with Esc
                self.deliver(result, lang: finalLang, remember: isSure)
            }
        }
    }

    private func deliver(_ result: Result<String, Error>, lang: String, remember: Bool) {
        escape.stop()
        state = .idle
        switch result {
        case .success(let text):
            if pref(Prefs.language) == "auto" && remember {
                UserDefaults.standard.set(lang, forKey: Prefs.lastLanguage)
            }
            hud.model.language = LangNames.full(lang)
            guard !text.isEmpty else {
                hud.model.phase = .error
                hud.model.text = "No speech recognized."
                hud.hide(after: 1.5)
                return
            }
            hud.model.phase = .done
            hud.model.text = text
            doneUntil = Date().addingTimeInterval(1.5)
            hud.hide(after: 1.2)
            if UserDefaults.standard.bool(forKey: Prefs.paste) {
                TextInserter.insert(text, restoreClipboard: UserDefaults.standard.bool(forKey: Prefs.restoreClipboard))
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        case .failure(let e):
            showError(e.localizedDescription)
        }
    }

    private func pref(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }

    private func showError(_ msg: String) {
        state = .idle
        hud.model.phase = .error
        hud.model.text = msg
        hud.model.language = ""
        hud.show()
        hud.hide(after: 3)
    }
}

MainActor.assumeIsolated {
    // Build-time helpers: render the app icon / a preview sheet of every pose, then exit.
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
        exit(AvatarImage.writeAppIcon(to: URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
    }
    if let i = args.firstIndex(of: "--render-preview"), i + 1 < args.count {
        exit(AvatarPreview.write(to: URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
