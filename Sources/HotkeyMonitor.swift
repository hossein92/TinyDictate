import AppKit

/// Which modifier key is double-tapped.
enum TriggerKey: String, CaseIterable {
    case command, rightCommand, leftCommand, option, rightOption, control, shift, fn

    var title: String {
        switch self {
        case .command: return "⌘ Command (هر دو)"
        case .rightCommand: return "⌘ Command راست"
        case .leftCommand: return "⌘ Command چپ"
        case .option: return "⌥ Option"
        case .rightOption: return "⌥ Option راست"
        case .control: return "⌃ Control"
        case .shift: return "⇧ Shift"
        case .fn: return "🌐 Fn"
        }
    }

    var keyCodes: Set<UInt16> {
        switch self {
        case .command: return [55, 54]
        case .rightCommand: return [54]
        case .leftCommand: return [55]
        case .option: return [58, 61]
        case .rightOption: return [61]
        case .control: return [59, 62]
        case .shift: return [56, 60]
        case .fn: return [63]
        }
    }
}

/// Detects a double tap of a modifier key, anywhere in the system.
/// A "tap" is: pressed alone, released quickly, with no other key or click in between.
final class HotkeyMonitor {
    var key: TriggerKey
    var interval: TimeInterval
    var onDoubleTap: (() -> Void)?
    var onEscape: (() -> Void)?

    private var monitors: [Any] = []
    private var downAt: TimeInterval?
    private var clean = false
    private var lastTapAt: TimeInterval = 0

    // Device-dependent (left/right) modifier bits.
    private static let deviceMask: [UInt16: UInt] = [
        55: 0x08, 54: 0x10,       // cmd L/R
        58: 0x20, 61: 0x40,       // option L/R
        59: 0x01, 62: 0x2000,     // control L/R
        56: 0x02, 60: 0x04,       // shift L/R
    ]
    private static let allDeviceBits: UInt = 0x08 | 0x10 | 0x20 | 0x40 | 0x01 | 0x2000 | 0x02 | 0x04

    init(key: TriggerKey, interval: TimeInterval) {
        self.key = key
        self.interval = interval
    }

    func start() {
        stop()
        let flags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flagsChanged(e) }
        let keys = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] e in
            self?.otherInput(e)
        }
        let localFlags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flagsChanged(e); return e }
        monitors = [flags, keys, localFlags].compactMap { $0 }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    private func otherInput(_ e: NSEvent) {
        clean = false
        lastTapAt = 0
        if e.type == .keyDown && e.keyCode == 53 { onEscape?() }
    }

    private func isDown(_ e: NSEvent) -> Bool {
        if e.keyCode == 63 { return e.modifierFlags.contains(.function) }
        guard let bit = Self.deviceMask[e.keyCode] else { return false }
        return e.modifierFlags.rawValue & bit != 0
    }

    /// True when no modifier other than the pressed key is held.
    private func alone(_ e: NSEvent) -> Bool {
        let raw = e.modifierFlags.rawValue
        if e.keyCode == 63 {
            return e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        }
        guard let bit = Self.deviceMask[e.keyCode] else { return false }
        return raw & Self.allDeviceBits & ~bit == 0
    }

    private func flagsChanged(_ e: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        guard key.keyCodes.contains(e.keyCode) else {
            // Another modifier: breaks the sequence.
            clean = false
            lastTapAt = 0
            return
        }
        if isDown(e) {
            downAt = now
            clean = alone(e)
        } else {
            defer { downAt = nil; clean = false }
            guard clean, let d = downAt, now - d < 0.35 else { lastTapAt = 0; return }
            if now - lastTapAt <= interval {
                lastTapAt = 0
                onDoubleTap?()
            } else {
                lastTapAt = now
            }
        }
    }
}
