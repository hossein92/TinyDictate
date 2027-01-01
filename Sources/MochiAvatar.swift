import AppKit
import SwiftUI

/// Mochi (Coucou's BotEngine, in Sources/Mochi) driven by TinyDictate's dictation stages.
struct MochiAvatarView: View {
    var mood: AvatarMood
    var level: CGFloat
    @StateObject private var engine = BotEngine()

    var body: some View {
        TimelineView(.animation(minimumInterval: MochiFrames.interval)) { tl in
            let frame = tl.date
            Canvas { ctx, size in MainActor.assumeIsolated {
                _ = frame   // redraw on every tick
                let look = mouseLook()
                engine.lookX = look.x
                engine.lookY = look.y
                if engine.isInListeningMode {
                    engine.listeningLevel += (min(1, level) - engine.listeningLevel) * 0.12
                    engine.listeningHasWords = level > 0.15
                }
                engine.update(dt: 0.05)
                engine.drawHandsBehind(context: ctx, size: size)
                engine.draw(context: ctx, size: size)
                engine.drawHandsAndExtras(context: ctx, size: size)
            } }
        }
        .onAppear { apply(mood, from: nil) }
        .onChange(of: mood) { [mood] new in apply(new, from: mood) }
    }

    private func apply(_ mood: AvatarMood, from old: AvatarMood?) {
        let wasListening = engine.isInListeningMode
        switch mood {
        case .idle:
            if wasListening { engine.exitListening(hadCommand: false) }
            engine.setState(.idle)
        case .listening:
            engine.setState(.idle)
            if !wasListening { engine.enterListening() }
        case .thinking:
            if wasListening { engine.exitListening(hadCommand: true) }
            engine.setState(.thinking)
        case .done:
            if wasListening { engine.exitListening(hadCommand: true) }
            engine.setState(.finished)
        case .error:
            if wasListening { engine.exitListening(hadCommand: false) }
            engine.setState(.error)
        case .cancelled:
            if wasListening { engine.exitListening(hadCommand: false) }
            engine.setState(.idle)
            engine.triggerEmote(.annoyed, duration: 1.2, silent: true)
        }
    }

    /// Where the HUD's Mochi is on screen (bottom-center, left side of the panel), toward the pointer.
    private func mouseLook() -> CGPoint {
        guard let screen = NSScreen.main else { return .zero }
        let bot = CGPoint(x: screen.visibleFrame.midX - 200, y: screen.visibleFrame.minY + 115)
        let m = NSEvent.mouseLocation
        return CGPoint(x: tanh((m.x - bot.x) / 260), y: tanh((m.y - bot.y) / 200))
    }
}

enum MochiFrames {
    /// 60 fps, 10 % short so a 60 Hz screen draws every frame (as Coucou does).
    static let interval: TimeInterval = 0.9 / 60
}

/// One still frame of Mochi, for the menu bar.
@MainActor
enum MochiStillImage {
    static func image(state: BotState, eye: EyeShape?, lookX: CGFloat, points: CGFloat) -> NSImage? {
        let view = Canvas { ctx, size in MainActor.assumeIsolated {
            let e = BotEngine()
            e.isMini = true
            e.state = state
            e.cfg = BotStates[state]!
            e.yaw = lookX
            if let eye {
                e.permanentEye = eye
                e.eyeOverride = eye
                e.eyeOverrideUntil = .greatestFiniteMagnitude
            }
            e.draw(context: ctx, size: size)
            if let badge = e.cfg.badge {
                e.badge = badge
                e.badgeS = 1
                e.drawHandsAndExtras(context: ctx, size: size)
            }
        } }
        .frame(width: points, height: points)
        let r = ImageRenderer(content: view)
        r.scale = 2
        return r.nsImage
    }
}
