import AppKit
import SwiftUI

@MainActor
final class HUDModel: ObservableObject {
    enum Phase { case listening, processing, done, error, cancelled }
    @Published var phase: Phase = .listening
    @Published var text = ""
    @Published var level: Float = 0
    @Published var language = ""
}

struct HUDView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AnimatedAvatar(mood: mood, level: CGFloat(model.level)).frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    if !model.language.isEmpty {
                        Text(model.language)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.2)))
                    }
                }
                Text(model.text.isEmpty ? placeholder : model.text)
                    .font(.system(size: 14))
                    .foregroundStyle(model.text.isEmpty ? .secondary : .primary)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 10)
        .frame(width: 460)
        .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.08)))
    }

    private var title: String {
        switch model.phase {
        case .listening: return "Listening — double-tap ⌘ to finish, Esc to cancel"
        case .processing: return "Transcribing…"
        case .done: return "Done"
        case .error: return "Error"
        case .cancelled: return "Cancelled"
        }
    }

    private var placeholder: String {
        model.phase == .listening ? "Start speaking…" : ""
    }

    private var mood: AvatarMood {
        switch model.phase {
        case .listening: return .listening
        case .processing: return .thinking
        case .done: return .done
        case .error: return .error
        case .cancelled: return .cancelled
        }
    }
}

/// A floating, non-activating panel at the bottom of the screen (doesn't steal focus from the app you type into).
@MainActor
final class HUDController {
    let model = HUDModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show() {
        hideWork?.cancel()
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
            p.isFloatingPanel = true
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: HUDView(model: model))
            p.contentView = host
            panel = p
        }
        guard let panel else { return }
        let size = panel.contentView?.fittingSize ?? NSSize(width: 460, height: 64)
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let f = screen.visibleFrame
        panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.minY + 80, width: size.width, height: size.height + 20), display: true)
        panel.orderFrontRegardless()
    }

    func hide(after delay: TimeInterval = 0) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }
}
