import AppKit
import SwiftUI

/// TinyDictate's characters. They share one skeleton (head, face, expressions, animations);
/// each one brings its own colors and ears. One drawing serves the HUD (animated),
/// the menu bar (template or colored) and the app icon.
struct AvatarPose: Equatable {
    enum Eyes: Equatable { case open, closed, happy, cross, sleepy }
    enum Mouth: Equatable { case none, small, open(CGFloat), smile, flat }

    var ears: CGFloat = 0.5        // 0 droopy … 1 perked straight up
    var earWiggle: CGFloat = 0     // -1 … 1, tilts both ears
    var eyes: Eyes = .open
    var look: CGPoint = .zero      // -1 … 1 in each axis
    var mouth: Mouth = .small
    var hop: CGFloat = 0           // 0 … 1, lifts the whole body
    var squash: CGFloat = 0        // 0 … 1, flattens the body (landing)
}

enum AvatarCharacter: String, CaseIterable, Identifiable {
    case mochi, snow, lilac, cocoa, pebble, blip
    var id: String { rawValue }

    static var current: AvatarCharacter {
        AvatarCharacter(rawValue: UserDefaults.standard.string(forKey: "character") ?? "") ?? .mochi
    }

    var name: String {
        switch self {
        case .mochi: return "Mochi"
        case .snow: return "Snow"
        case .lilac: return "Lilac"
        case .cocoa: return "Cocoa"
        case .pebble: return "Pebble"
        case .blip: return "Blip"
        }
    }

    var subtitle: String {
        switch self {
        case .mochi: return "From Coucou"
        case .snow: return "White bunny"
        case .lilac: return "Purple bunny"
        case .cocoa: return "Little bear"
        case .pebble: return "Gray kitten"
        case .blip: return "Tiny alien"
        }
    }

    enum Ears { case long, round, pointy, antenna }

    struct Style {
        var top: Color
        var bottom: Color
        var edge: Color
        var edgeWidth: CGFloat      // × size
        var inner: Color
        var cheek: Color
        var ears: Ears
        var highlight = true
        var eyeShine = false
        var muzzle: Color? = nil
        var whiskers = false
        var accent: Color = .pink   // antenna ball
    }

    var style: Style {
        switch self {
        case .mochi, .snow:   // Mochi draws itself (MochiAvatar.swift); this style is unused for it
            return Style(top: .white, bottom: Color(red: 0.84, green: 0.89, blue: 0.97),
                         edge: Color(red: 0.55, green: 0.62, blue: 0.75).opacity(0.35), edgeWidth: 0.012,
                         inner: Color(red: 1.00, green: 0.86, blue: 0.90),
                         cheek: Color(red: 1.00, green: 0.70, blue: 0.78).opacity(0.35), ears: .long)
        case .lilac:
            return Style(top: Color(red: 0.84, green: 0.79, blue: 1.00), bottom: Color(red: 0.76, green: 0.69, blue: 0.98),
                         edge: Color(red: 0.17, green: 0.14, blue: 0.27), edgeWidth: 0.028,
                         inner: Color(red: 1.00, green: 0.71, blue: 0.80),
                         cheek: Color(red: 1.00, green: 0.62, blue: 0.72).opacity(0.75), ears: .long,
                         highlight: false, eyeShine: true)
        case .cocoa:
            return Style(top: Color(red: 0.86, green: 0.67, blue: 0.48), bottom: Color(red: 0.72, green: 0.52, blue: 0.35),
                         edge: Color(red: 0.40, green: 0.26, blue: 0.15).opacity(0.45), edgeWidth: 0.014,
                         inner: Color(red: 0.96, green: 0.82, blue: 0.70),
                         cheek: Color(red: 1.00, green: 0.55, blue: 0.50).opacity(0.35), ears: .round,
                         muzzle: Color(red: 0.98, green: 0.90, blue: 0.80))
        case .pebble:
            return Style(top: Color(red: 0.86, green: 0.87, blue: 0.90), bottom: Color(red: 0.70, green: 0.72, blue: 0.77),
                         edge: Color(red: 0.35, green: 0.37, blue: 0.43).opacity(0.4), edgeWidth: 0.013,
                         inner: Color(red: 1.00, green: 0.80, blue: 0.85),
                         cheek: Color(red: 1.00, green: 0.66, blue: 0.74).opacity(0.4), ears: .pointy, whiskers: true)
        case .blip:
            return Style(top: Color(red: 0.72, green: 0.96, blue: 0.84), bottom: Color(red: 0.45, green: 0.84, blue: 0.68),
                         edge: Color(red: 0.13, green: 0.40, blue: 0.30).opacity(0.4), edgeWidth: 0.013,
                         inner: .clear, cheek: Color(red: 1.00, green: 0.60, blue: 0.70).opacity(0.35), ears: .antenna,
                         accent: Color(red: 1.00, green: 0.55, blue: 0.68))
        }
    }
}

enum AvatarPalette {
    case color, template
    var line: Color { Color(red: 0.11, green: 0.12, blue: 0.17) }
}

/// Draws a pose of a character into a square of side `s`.
func drawAvatar(_ ctx: inout GraphicsContext, size s: CGFloat, pose p: AvatarPose, palette: AvatarPalette,
                character: AvatarCharacter) {
    let st = character.style
    let color = palette == .color
    let top = color ? st.top : .black
    let bottom = color ? st.bottom : .black
    let inner = color ? st.inner : .clear
    let edgeW = color ? max(0.6, st.edgeWidth * s) : 0

    let lift = p.hop * 0.07 * s
    let headW = 0.66 * s * (1 + p.squash * 0.08)
    let headH = 0.54 * s * (1 - p.squash * 0.10)
    let cx = 0.5 * s
    let baseY: CGFloat = st.ears == .long ? 0.69 : (st.ears == .antenna ? 0.64 : 0.6)
    let cy = baseY * s - lift + p.squash * 0.03 * s
    let head = CGRect(x: cx - headW / 2, y: cy - headH / 2, width: headW, height: headH)
    let bodyFill = GraphicsContext.Shading.linearGradient(
        Gradient(colors: [top, top, bottom]),
        startPoint: CGPoint(x: cx, y: head.minY), endPoint: CGPoint(x: cx, y: head.maxY))

    // Body (ears + head) in one layer, so the soft shadow falls under the whole shape.
    var bodyCtx = ctx
    if color {
        bodyCtx.addFilter(.shadow(color: Color(red: 0.2, green: 0.3, blue: 0.5).opacity(0.22), radius: 0.035 * s, x: 0, y: 0.02 * s))
    }
    bodyCtx.drawLayer { g in
        switch st.ears {
        case .long:
            let spread = (1 - p.ears) * 55 + 6
            for side in [-1.0, 1.0] {
                var e = g
                e.translateBy(x: cx + side * 0.15 * s, y: cy - headH * 0.36)
                e.rotate(by: .degrees(side * spread + Double(p.earWiggle) * 10))
                let earW = 0.17 * s, earH = 0.40 * s
                let ear = Path(roundedRect: CGRect(x: -earW / 2, y: -earH, width: earW, height: earH + 0.06 * s),
                               cornerRadius: earW / 2)
                e.fill(ear, with: .linearGradient(Gradient(colors: [top, top, bottom]),
                                                  startPoint: CGPoint(x: 0, y: -earH), endPoint: CGPoint(x: 0, y: earH * 0.6)))
                if edgeW > 0 { e.stroke(ear, with: .color(st.edge), lineWidth: edgeW) }
                e.fill(Path(roundedRect: CGRect(x: -earW * 0.2, y: -earH * 0.84, width: earW * 0.4, height: earH * 0.66),
                            cornerRadius: earW * 0.2), with: .color(inner))
            }
        case .round:
            let spread = (1 - p.ears) * 30 + 38
            for side in [-1.0, 1.0] {
                var e = g
                e.translateBy(x: cx, y: cy)
                e.rotate(by: .degrees(side * spread + Double(p.earWiggle) * 6))
                let r = 0.11 * s, d = headH * 0.5 + (p.ears - 0.5) * 0.03 * s
                let ear = Path(ellipseIn: CGRect(x: -r, y: -d - r, width: r * 2, height: r * 2))
                e.fill(ear, with: .color(top))
                if edgeW > 0 { e.stroke(ear, with: .color(st.edge), lineWidth: edgeW) }
                e.fill(Path(ellipseIn: CGRect(x: -r * 0.55, y: -d - r * 0.55, width: r * 1.1, height: r * 1.1)), with: .color(inner))
            }
        case .pointy:
            let spread = (1 - p.ears) * 40 + 8
            for side in [-1.0, 1.0] {
                var e = g
                e.translateBy(x: cx + side * 0.17 * s, y: cy - headH * 0.32)
                e.rotate(by: .degrees(side * spread + Double(p.earWiggle) * 8))
                let w = 0.22 * s, h = 0.22 * s
                var ear = Path()
                ear.move(to: CGPoint(x: -w / 2, y: 0.04 * s))
                ear.addQuadCurve(to: CGPoint(x: w / 2, y: 0.04 * s), control: CGPoint(x: 0, y: -h * 2.05))
                ear.closeSubpath()
                e.fill(ear, with: .color(top))
                if edgeW > 0 { e.stroke(ear, with: .color(st.edge), lineWidth: edgeW) }
                var inn = Path()
                inn.move(to: CGPoint(x: -w * 0.26, y: -0.01 * s))
                inn.addQuadCurve(to: CGPoint(x: w * 0.26, y: -0.01 * s), control: CGPoint(x: 0, y: -h * 1.5))
                inn.closeSubpath()
                e.fill(inn, with: .color(inner))
            }
        case .antenna:
            var e = g
            e.translateBy(x: cx, y: head.minY + 0.02 * s)
            e.rotate(by: .degrees((1 - p.ears) * 50 + Double(p.earWiggle) * 14))
            let len = 0.2 * s
            var stalk = Path()
            stalk.move(to: .zero)
            stalk.addQuadCurve(to: CGPoint(x: 0, y: -len), control: CGPoint(x: 0.03 * s, y: -len * 0.5))
            e.stroke(stalk, with: .color(color ? st.bottom : .black), style: StrokeStyle(lineWidth: 0.035 * s, lineCap: .round))
            let br = 0.05 * s
            let ball = Path(ellipseIn: CGRect(x: -br, y: -len - br, width: br * 2, height: br * 2))
            e.fill(ball, with: .color(color ? st.accent : .black))
            if edgeW > 0 { e.stroke(ball, with: .color(st.edge), lineWidth: edgeW) }
        }

        let headPath = Path(ellipseIn: head)
        g.fill(headPath, with: bodyFill)
        if edgeW > 0 { g.stroke(headPath, with: .color(st.edge), lineWidth: edgeW) }
        if color && st.highlight {
            let hl = CGRect(x: head.minX + headW * 0.16, y: head.minY + headH * 0.08, width: headW * 0.34, height: headH * 0.22)
            g.fill(Path(ellipseIn: hl), with: .color(.white.opacity(0.55)))
        }
        if color, let muzzle = st.muzzle {
            let mw = 0.24 * s, mh = 0.16 * s
            g.fill(Path(ellipseIn: CGRect(x: cx - mw / 2 + p.look.x * 0.02 * s, y: cy + 0.03 * s, width: mw, height: mh)),
                   with: .color(muzzle))
        }
    }

    // Face features: drawn in line color, or punched out of the template.
    var face = ctx
    if palette == .template { face.blendMode = .destinationOut }
    let ink = GraphicsContext.Shading.color(palette.line)
    let lookX = p.look.x * 0.035 * s, lookY = p.look.y * 0.02 * s
    let eyeY = cy - 0.02 * s + lookY
    let eyeR = 0.052 * s
    let lw = max(1, 0.035 * s)
    for side in [-1.0, 1.0] {
        let ex = cx + side * 0.12 * s + lookX
        switch p.eyes {
        case .open:
            if st.eyeShine {
                face.fill(Path(ellipseIn: CGRect(x: ex - eyeR, y: eyeY - eyeR * 1.15, width: eyeR * 2, height: eyeR * 2.3)), with: ink)
                if color {
                    let gl = eyeR * 0.45
                    face.fill(Path(ellipseIn: CGRect(x: ex - eyeR * 0.5, y: eyeY - eyeR * 0.9, width: gl, height: gl)), with: .color(.white))
                }
            } else {
                face.fill(Path(ellipseIn: CGRect(x: ex - eyeR * 0.8, y: eyeY - eyeR * 1.15, width: eyeR * 1.6, height: eyeR * 2.3)), with: ink)
            }
        case .closed, .sleepy:
            var l = Path()
            l.move(to: CGPoint(x: ex - eyeR, y: eyeY))
            l.addQuadCurve(to: CGPoint(x: ex + eyeR, y: eyeY),
                           control: CGPoint(x: ex, y: eyeY + (p.eyes == .sleepy ? eyeR * 0.9 : eyeR * 0.3)))
            face.stroke(l, with: ink, style: StrokeStyle(lineWidth: lw, lineCap: .round))
        case .happy:
            var l = Path()
            l.move(to: CGPoint(x: ex - eyeR, y: eyeY + eyeR * 0.4))
            l.addQuadCurve(to: CGPoint(x: ex + eyeR, y: eyeY + eyeR * 0.4), control: CGPoint(x: ex, y: eyeY - eyeR * 1.4))
            face.stroke(l, with: ink, style: StrokeStyle(lineWidth: lw, lineCap: .round))
        case .cross:
            var l = Path()
            l.move(to: CGPoint(x: ex - eyeR, y: eyeY - eyeR)); l.addLine(to: CGPoint(x: ex + eyeR, y: eyeY + eyeR))
            l.move(to: CGPoint(x: ex + eyeR, y: eyeY - eyeR)); l.addLine(to: CGPoint(x: ex - eyeR, y: eyeY + eyeR))
            face.stroke(l, with: ink, style: StrokeStyle(lineWidth: lw * 0.9, lineCap: .round))
        }
        if color {
            let cr = 0.05 * s
            ctx.fill(Path(ellipseIn: CGRect(x: cx + side * 0.2 * s - cr, y: cy + 0.06 * s, width: cr * 2, height: cr * 1.3)),
                     with: .color(st.cheek))
        }
        if st.whiskers && s >= 30 {
            for k in [-1.0, 1.0] {
                var w = Path()
                let wx = cx + side * 0.2 * s, wy = cy + 0.08 * s + k * 0.025 * s
                w.move(to: CGPoint(x: wx, y: wy))
                w.addLine(to: CGPoint(x: wx + side * 0.12 * s, y: wy + k * 0.02 * s))
                face.stroke(w, with: .color(palette.line.opacity(0.55)), style: StrokeStyle(lineWidth: lw * 0.35, lineCap: .round))
            }
        }
    }
    if st.muzzle != nil || st.whiskers {
        // A small nose above the mouth.
        let nw = 0.05 * s
        face.fill(Path(ellipseIn: CGRect(x: cx + lookX * 0.6 - nw / 2, y: cy + 0.045 * s + lookY, width: nw, height: nw * 0.7)), with: ink)
    }

    let my = cy + 0.09 * s + lookY + (st.muzzle != nil || st.whiskers ? 0.015 * s : 0)
    let mx = cx + lookX * 0.6
    switch p.mouth {
    case .none: break
    case .small:
        var m = Path()
        m.move(to: CGPoint(x: mx - 0.03 * s, y: my)); m.addQuadCurve(to: CGPoint(x: mx + 0.03 * s, y: my), control: CGPoint(x: mx, y: my + 0.03 * s))
        face.stroke(m, with: ink, style: StrokeStyle(lineWidth: lw * 0.7, lineCap: .round))
    case .open(let amount):
        let h = (0.025 + 0.05 * amount) * s
        face.fill(Path(ellipseIn: CGRect(x: mx - 0.035 * s, y: my - h / 3, width: 0.07 * s, height: h)), with: ink)
    case .smile:
        var m = Path()
        m.move(to: CGPoint(x: mx - 0.06 * s, y: my - 0.01 * s)); m.addQuadCurve(to: CGPoint(x: mx + 0.06 * s, y: my - 0.01 * s), control: CGPoint(x: mx, y: my + 0.07 * s))
        face.stroke(m, with: ink, style: StrokeStyle(lineWidth: lw * 0.8, lineCap: .round))
    case .flat:
        var m = Path()
        m.move(to: CGPoint(x: mx - 0.035 * s, y: my + 0.01 * s)); m.addLine(to: CGPoint(x: mx + 0.035 * s, y: my + 0.01 * s))
        face.stroke(m, with: ink, style: StrokeStyle(lineWidth: lw * 0.7, lineCap: .round))
    }
}

struct AvatarCanvas: View {
    var pose: AvatarPose
    var palette: AvatarPalette = .color
    var character: AvatarCharacter = .snow

    var body: some View {
        Canvas { ctx, size in
            if character == .mochi {
                MainActor.assumeIsolated { drawMochiStill(ctx, size: size, pose: pose) }
            } else {
                var c = ctx
                drawAvatar(&c, size: min(size.width, size.height), pose: pose, palette: palette, character: character)
            }
        }
    }
}

// MARK: Poses per app state

enum AvatarMood { case idle, listening, thinking, done, error, cancelled }

extension AvatarPose {
    /// The pose at time `t` (seconds) for a mood, with the current voice level (0…1).
    static func animated(_ mood: AvatarMood, t: Double, level: CGFloat, look: CGPoint, moodStart: Double) -> AvatarPose {
        var p = AvatarPose()
        p.look = look
        let blink = t.truncatingRemainder(dividingBy: 3.7) < 0.12
        switch mood {
        case .idle:
            p.ears = 0.5 + 0.05 * CGFloat(sin(t * 1.3))
            p.eyes = blink ? .closed : .open
        case .listening:
            p.ears = 0.9 + 0.1 * level
            p.earWiggle = level * CGFloat(sin(t * 18)) * 0.8
            p.eyes = blink ? .closed : .open
            p.mouth = level > 0.12 ? .open(min(1, level * 1.4)) : .small
            p.hop = level * 0.25
        case .thinking:
            p.ears = 0.75
            p.earWiggle = CGFloat(sin(t * 3))
            p.eyes = .open
            p.look = CGPoint(x: CGFloat(sin(t * 2.2)), y: -0.8)
            p.mouth = .flat
        case .done:
            let k = t - moodStart
            let jump = k < 0.5 ? CGFloat(sin(k / 0.5 * .pi)) : 0
            p.hop = jump
            p.squash = k >= 0.5 && k < 0.65 ? CGFloat(sin((k - 0.5) / 0.15 * .pi)) : 0
            p.ears = 0.85
            p.eyes = .happy
            p.mouth = .smile
        case .error:
            p.ears = 0.2
            p.earWiggle = CGFloat(sin(t * 9)) * 0.4
            p.eyes = .cross
            p.mouth = .flat
        case .cancelled:
            p.ears = 0.05
            p.eyes = .sleepy
            p.mouth = .flat
        }
        return p
    }
}

/// The animated avatar for the HUD. Its eyes follow the mouse.
/// A still Mochi for a pose (Settings tiles, previews): Coucou's engine, one frame.
@MainActor
func drawMochiStill(_ ctx: GraphicsContext, size: CGSize, pose p: AvatarPose) {
    let e = BotEngine()
    e.isMini = true
    let state: BotState = p.eyes == .cross ? .error : (p.mouth == .flat && p.eyes == .open ? .thinking : .idle)
    e.state = state
    e.cfg = BotStates[state]!
    e.yaw = p.look.x * 0.5
    e.pitch = p.look.y * 0.3
    let eye: EyeShape? = {
        switch p.eyes {
        case .open: return nil
        case .closed: return .closed
        case .happy: return .happy
        case .cross: return nil
        case .sleepy: return .tired
        }
    }()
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
}

struct AnimatedAvatar: View {
    var mood: AvatarMood
    var level: CGFloat
    /// nil: the character picked in Settings.
    var character: AvatarCharacter? = nil
    @AppStorage("character") private var picked = AvatarCharacter.mochi.rawValue
    @State private var moodStart = Date().timeIntervalSinceReferenceDate

    var body: some View {
        let who = character ?? AvatarCharacter(rawValue: picked) ?? .mochi
        Group {
            if who == .mochi {
                MochiAvatarView(mood: mood, level: level)
            } else {
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    AvatarCanvas(pose: .animated(mood, t: t, level: level, look: mouseLook(), moodStart: moodStart),
                                 character: who)
                }
            }
        }
        .onChange(of: mood) { _ in moodStart = Date().timeIntervalSinceReferenceDate }
    }

    /// Direction from the HUD (bottom-center of the main screen) to the mouse.
    private func mouseLook() -> CGPoint {
        let m = NSEvent.mouseLocation
        guard let f = NSScreen.main?.frame else { return .zero }
        let dx = (m.x - f.midX) / (f.width / 2)
        let dy = (m.y - (f.minY + 110)) / f.height
        return CGPoint(x: max(-1, min(1, dx * 1.5)), y: max(-1, min(1, -dy * 2)))
    }
}

// MARK: Images (menu bar, app icon)

@MainActor
enum AvatarImage {
    static func image(_ pose: AvatarPose, palette: AvatarPalette, character: AvatarCharacter, points: CGFloat) -> NSImage? {
        let r = ImageRenderer(content: AvatarCanvas(pose: pose, palette: palette, character: character).frame(width: points, height: points))
        r.scale = 2
        guard let img = r.nsImage else { return nil }
        img.isTemplate = palette == .template
        return img
    }

    /// Writes a 1024×1024 PNG app icon: the character on a soft rounded square.
    /// Writes a 1024×1024 PNG app icon: Mochi listening, over a few sound bars, on a deep blue square.
    static func writeAppIcon(to url: URL) -> Bool {
        let bars: [CGFloat] = [0.35, 0.6, 1.0, 0.75, 0.45, 0.85, 0.5, 0.3]
        let view = ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.42, blue: 0.98), Color(red: 0.10, green: 0.16, blue: 0.48)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 824, height: 824)
            // Voice bars under Mochi.
            HStack(alignment: .center, spacing: 22) {
                ForEach(bars.indices, id: \.self) { i in
                    Capsule().fill(Color.white.opacity(0.28)).frame(width: 30, height: 40 + 110 * bars[i])
                }
            }
            .offset(y: 250)
            AvatarCanvas(pose: AvatarPose(look: CGPoint(x: 0.25, y: -0.1)), character: .mochi)
                .frame(width: 700, height: 700)
                .offset(y: -40)
        }
        .frame(width: 1024, height: 1024)
        let r = ImageRenderer(content: view)
        r.scale = 1
        guard let cg = r.cgImage else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}

/// A sheet of every character in every mood, plus the menu-bar template versions, for checking the design.
@MainActor
enum AvatarPreview {
    static func write(to url: URL) -> Bool {
        let moods: [(String, AvatarPose)] = [
            ("idle", .animated(.idle, t: 1, level: 0, look: .zero, moodStart: 0)),
            ("listening", .animated(.listening, t: 1.03, level: 0.8, look: CGPoint(x: -0.6, y: 0), moodStart: 0)),
            ("thinking", .animated(.thinking, t: 0.4, level: 0, look: .zero, moodStart: 0)),
            ("done", .animated(.done, t: 0.25, level: 0, look: .zero, moodStart: 0)),
            ("error", .animated(.error, t: 0, level: 0, look: .zero, moodStart: 0)),
            ("cancelled", .animated(.cancelled, t: 0, level: 0, look: .zero, moodStart: 0)),
        ]
        let view = VStack(alignment: .leading, spacing: 10) {
            ForEach(AvatarCharacter.allCases) { c in
                HStack(spacing: 14) {
                    Text(c.name).font(.system(size: 14, weight: .semibold)).frame(width: 60, alignment: .leading)
                    ForEach(moods, id: \.0) { m in
                        AvatarCanvas(pose: m.1, character: c).frame(width: 110, height: 110)
                    }
                    HStack(spacing: 8) {
                        AvatarCanvas(pose: moods[0].1, palette: .template, character: c).frame(width: 20, height: 20)
                        AvatarCanvas(pose: moods[1].1, palette: .template, character: c).frame(width: 20, height: 20)
                        AvatarCanvas(pose: moods[0].1, palette: .template, character: c).frame(width: 40, height: 40)
                    }
                }
            }
        }
        .padding(24)
        .background(Color(white: 0.93))
        let r = ImageRenderer(content: view)
        r.scale = 2
        guard let cg = r.cgImage, let d = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return false }
        return (try? d.write(to: url)) != nil
    }
}
