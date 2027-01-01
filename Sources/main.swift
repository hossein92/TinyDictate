import AppKit
import AVFoundation
import ServiceManagement

// MARK: - Floating status pill (never takes focus)

final class HUD {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let dot = NSView()

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 40),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let bg = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        bg.material = .hudWindow
        bg.state = .active
        bg.blendingMode = .behindWindow
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 20
        bg.layer?.masksToBounds = true
        panel.contentView = bg

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 6
        dot.frame = NSRect(x: 16, y: 14, width: 12, height: 12)
        bg.addSubview(dot)

        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        label.frame = NSRect(x: 36, y: 10, width: 196, height: 20)
        bg.addSubview(label)
    }

    func show(_ text: String, color: NSColor) {
        label.stringValue = text
        dot.layer?.backgroundColor = color.cgColor
        dot.alphaValue = 1
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + 80))
        }
        panel.orderFrontRegardless()
    }

    func level(_ v: Float) {
        // Pulse the dot with the microphone level.
        dot.alphaValue = CGFloat(0.35 + min(1, Double(v) * 4) * 0.65)
    }

    func hide() { panel.orderOut(nil) }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    enum State { case idle, recording, transcribing }

    private var statusItem: NSStatusItem!
    private let recorder = AudioRecorder()
    private var transcriber: Transcriber!
    private var hotkey: HotkeyMonitor!
    private let hud = HUD()
    private let work = DispatchQueue(label: "tinydictate.asr", qos: .userInitiated)
    private var state: State = .idle { didSet { updateIcon() } }
    private var maxTimer: Timer?
    private let defaults = UserDefaults.standard

    private var mode: Transcriber.LanguageMode {
        get { Transcriber.LanguageMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: "mode") }
    }
    private var triggerKey: TriggerKey {
        get { TriggerKey(rawValue: defaults.string(forKey: "key") ?? "") ?? .command }
        set { defaults.set(newValue.rawValue, forKey: "key") }
    }
    private var tapInterval: Double {
        get { let v = defaults.double(forKey: "interval"); return v > 0 ? v : 0.4 }
        set { defaults.set(newValue, forKey: "interval") }
    }
    private var sounds: Bool {
        get { defaults.object(forKey: "sounds") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "sounds") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let modelsDir = Bundle.main.resourceURL!.appendingPathComponent("models")
        transcriber = Transcriber(modelsDir: modelsDir)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateIcon()
        rebuildMenu()

        hotkey = HotkeyMonitor(key: triggerKey, interval: tapInterval)
        hotkey.onDoubleTap = { [weak self] in DispatchQueue.main.async { self?.toggle() } }
        hotkey.onEscape = { [weak self] in DispatchQueue.main.async { self?.cancel() } }
        hotkey.start()

        recorder.onLevel = { [weak self] v in DispatchQueue.main.async { self?.hud.level(v) } }

        // Permissions: Accessibility (global hotkey + paste) and Microphone.
        if !TextInserter.isTrusted(prompt: true) {
            waitForAccessibility()
        }
        AVCaptureDevice.requestAccess(for: .audio) { _ in }

        let m = mode
        work.async { [transcriber] in transcriber?.preload(mode: m) }
    }

    /// Global key monitors only work once Accessibility is granted; re-arm them when it is.
    private func waitForAccessibility() {
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
            if TextInserter.isTrusted(prompt: false) {
                t.invalidate()
                self?.hotkey.start()
                self?.rebuildMenu()
            }
        }
    }

    // MARK: Recording flow

    private func toggle() {
        switch state {
        case .idle: startRecording()
        case .recording: stopAndTranscribe()
        case .transcribing: break
        }
    }

    private func startRecording() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { if ok { self.startRecording() } else { self.showMicAlert() } }
            }
            return
        }
        do {
            try recorder.start()
        } catch {
            flash(error.localizedDescription)
            return
        }
        if sounds { NSSound(named: "Tink")?.play() }
        state = .recording
        hud.show("در حال گوش دادن…  (\(mode == .auto ? "خودکار" : mode.title))", color: .systemRed)
        maxTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in self?.stopAndTranscribe() }
    }

    private func stopAndTranscribe() {
        maxTimer?.invalidate()
        let pcm = recorder.stop()
        if sounds { NSSound(named: "Pop")?.play() }
        state = .transcribing
        hud.show("در حال تبدیل به متن…", color: .systemOrange)
        let m = mode
        work.async { [weak self] in
            guard let self else { return }
            let result = Result { try self.transcriber.transcribe(pcm, mode: m) }
            DispatchQueue.main.async {
                self.state = .idle
                switch result {
                case .success(let text) where !text.isEmpty:
                    self.hud.hide()
                    TextInserter.insert(text)
                case .success:
                    self.flash("صدایی شنیده نشد")
                case .failure(let e):
                    self.flash(e.localizedDescription)
                }
            }
        }
    }

    private func cancel() {
        guard state == .recording else { return }
        maxTimer?.invalidate()
        recorder.stop()
        state = .idle
        flash("لغو شد")
    }

    private func flash(_ text: String) {
        hud.show(text, color: .systemGray)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.state == .idle { self?.hud.hide() }
        }
    }

    private func showMicAlert() {
        let a = NSAlert()
        a.messageText = "دسترسی میکروفون لازم است"
        a.informativeText = "در System Settings › Privacy & Security › Microphone، TinyDictate را فعال کنید."
        a.runModal()
    }

    // MARK: Menu

    private func updateIcon() {
        let name: String
        switch state {
        case .idle: name = "mic"
        case .recording: name = "mic.fill"
        case .transcribing: name = "ellipsis.circle"
        }
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "TinyDictate")
        img?.isTemplate = state != .recording
        statusItem?.button?.image = state == .recording
            ? img?.withSymbolConfiguration(.init(paletteColors: [.systemRed]))
            : img
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let trusted = TextInserter.isTrusted(prompt: false)

        let hint = NSMenuItem(title: "برای شروع/پایان: دوبار \(triggerKey.title)", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        let esc = NSMenuItem(title: "Esc: لغو ضبط", action: nil, keyEquivalent: "")
        esc.isEnabled = false
        menu.addItem(esc)
        if !trusted {
            menu.addItem(item("⚠️ دسترسی Accessibility را بدهید…", #selector(openAccessibility)))
        }
        menu.addItem(.separator())

        // Language
        let langMenu = NSMenu()
        for m in Transcriber.LanguageMode.allCases {
            let it = item(m.title, #selector(pickLanguage(_:)))
            it.representedObject = m.rawValue
            it.state = m == mode ? .on : .off
            langMenu.addItem(it)
        }
        let langItem = NSMenuItem(title: "زبان", action: nil, keyEquivalent: "")
        langItem.submenu = langMenu
        menu.addItem(langItem)

        // Trigger key
        let keyMenu = NSMenu()
        for k in TriggerKey.allCases {
            let it = item(k.title, #selector(pickKey(_:)))
            it.representedObject = k.rawValue
            it.state = k == triggerKey ? .on : .off
            keyMenu.addItem(it)
        }
        let keyItem = NSMenuItem(title: "کلید میان‌بر (دوبار زدن)", action: nil, keyEquivalent: "")
        keyItem.submenu = keyMenu
        menu.addItem(keyItem)

        // Double-tap speed
        let speedMenu = NSMenu()
        for (title, v) in [("سریع (۰٫۳ ثانیه)", 0.3), ("معمولی (۰٫۴ ثانیه)", 0.4), ("آرام (۰٫۶ ثانیه)", 0.6)] {
            let it = item(title, #selector(pickSpeed(_:)))
            it.representedObject = v
            it.state = abs(v - tapInterval) < 0.01 ? .on : .off
            speedMenu.addItem(it)
        }
        let speedItem = NSMenuItem(title: "سرعت دوبار زدن", action: nil, keyEquivalent: "")
        speedItem.submenu = speedMenu
        menu.addItem(speedItem)

        let snd = item("صدای شروع/پایان", #selector(toggleSounds))
        snd.state = sounds ? .on : .off
        menu.addItem(snd)

        let login = item("اجرا هنگام ورود به مک", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(item("خروج", #selector(quit), key: "q"))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        it.target = self
        return it
    }

    @objc private func pickLanguage(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let m = Transcriber.LanguageMode(rawValue: raw) else { return }
        mode = m
        rebuildMenu()
        work.async { [transcriber] in transcriber?.preload(mode: m) }
    }

    @objc private func pickKey(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let k = TriggerKey(rawValue: raw) else { return }
        triggerKey = k
        hotkey.key = k
        rebuildMenu()
    }

    @objc private func pickSpeed(_ s: NSMenuItem) {
        guard let v = s.representedObject as? Double else { return }
        tapInterval = v
        hotkey.interval = v
        rebuildMenu()
    }

    @objc private func toggleSounds() { sounds.toggle(); rebuildMenu() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            flash("ناموفق: اپ را به پوشه Applications ببرید")
        }
        rebuildMenu()
    }

    @objc private func openAccessibility() {
        _ = TextInserter.isTrusted(prompt: true)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
