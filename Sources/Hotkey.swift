import AppKit

/// Fires when ⌘ is tapped twice quickly (alone — ⌘C, ⌘⇧ etc. don't count).
final class DoubleCommandMonitor {
    var onDoubleTap: (() -> Void)?
    /// Max time between the two taps.
    var interval: TimeInterval = 0.4

    private var monitors: [Any] = []
    private var cmdDownAt: TimeInterval?
    private var lastTapAt: TimeInterval = 0
    private var dirty = false   // another key or modifier was used while ⌘ was down

    func start() {
        stop()
        let flags: (NSEvent) -> Void = { [weak self] e in self?.flagsChanged(e) }
        let key: (NSEvent) -> Void = { [weak self] _ in self?.dirty = true; self?.lastTapAt = 0 }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: key) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { key($0); return $0 }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func flagsChanged(_ e: NSEvent) {
        let f = e.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        let now = e.timestamp
        let isCmdKey = e.keyCode == 55 || e.keyCode == 54

        if f == .command && isCmdKey {
            cmdDownAt = now
            dirty = false
        } else if f.isEmpty, let down = cmdDownAt, isCmdKey {
            cmdDownAt = nil
            guard !dirty, now - down < 0.35 else { lastTapAt = 0; return }
            if lastTapAt > 0 && now - lastTapAt < interval {
                lastTapAt = 0
                onDoubleTap?()
            } else {
                lastTapAt = now
            }
        } else {
            // Other modifiers in play: not a clean ⌘ tap.
            dirty = true
            lastTapAt = 0
            if !f.contains(.command) { cmdDownAt = nil }
        }
    }
}

/// Puts text into the focused app: via the pasteboard and a synthetic ⌘V (needs Accessibility).
enum TextInserter {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func askForAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func insert(_ text: String, restoreClipboard: Bool) {
        let pb = NSPasteboard.general
        let saved: [(NSPasteboard.PasteboardType, Data)] = restoreClipboard
            ? (pb.pasteboardItems?.first?.types ?? []).compactMap { t in pb.data(forType: t).map { (t, $0) } }
            : []
        pb.clearContents()
        pb.setString(text, forType: .string)
        let changeCount = pb.changeCount

        guard isTrusted else { return }   // text stays on the clipboard for a manual ⌘V
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        if restoreClipboard && !saved.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard pb.changeCount == changeCount else { return }  // user copied something meanwhile
                pb.clearContents()
                let item = NSPasteboardItem()
                for (t, d) in saved { item.setData(d, forType: t) }
                pb.writeObjects([item])
            }
        }
    }
}

/// While dictating, catches Esc system-wide and swallows it (so it doesn't also close a dialog in the
/// app you're typing into). Uses an event tap (Accessibility); falls back to a plain monitor.
final class EscapeInterceptor {
    var onEscape: (() -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var fallback: [Any] = []

    func start() {
        guard tap == nil && fallback.isEmpty else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, user in
            guard let user else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<EscapeInterceptor>.fromOpaque(user).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 53 {
                DispatchQueue.main.async { me.onEscape?() }
                return nil   // swallow
            }
            return Unmanaged.passUnretained(event)
        }
        if let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                     eventsOfInterest: mask, callback: callback,
                                     userInfo: Unmanaged.passUnretained(self).toOpaque()) {
            tap = t
            source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
        } else {
            let handler: (NSEvent) -> Void = { [weak self] e in if e.keyCode == 53 { self?.onEscape?() } }
            if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler) { fallback.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in
                if e.keyCode == 53 { handler(e); return nil }
                return e
            }) { fallback.append(m) }
        }
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
        fallback.forEach(NSEvent.removeMonitor)
        fallback.removeAll()
    }
}
