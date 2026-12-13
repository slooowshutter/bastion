import AppKit
import SwiftUI

/// The rows in a chat share one image. Scrolling through a long history
/// should not host another SwiftUI hierarchy for each answer.
@MainActor
final class ChatAgentMark {
    static let turnDuration: TimeInterval = 1.6
    static let trackAlpha: CGFloat = 0.28

    private struct Key: Equatable {
        let chat: String
        let look: DashboardLook
        let scale: CGFloat
        let side: CGFloat
    }

    private var cached: (key: Key, image: NSImage)?

    /// Returns the start of the remaining line, leaving space for the label on narrow rows.
    func place(in line: NSView, chat: String?, gap: CGFloat, scale: CGFloat, working: Bool = false) -> CGFloat {
        let side = min(Theme.Chat.workingLineHeight, line.bounds.height)
        let next = side + gap
        let reserved = working ? Theme.Chat.workingDot + Theme.Chat.workingGap : 0
        guard let chat, !chat.isEmpty, line.bounds.width >= next + reserved + side else { return 0 }
        guard let image = image(for: chat, side: Theme.Chat.workingLineHeight, scale: scale) else { return 0 }
        let mark = ChatAgentImage(frame: NSRect(x: 0, y: (line.bounds.height - side) / 2, width: side, height: side))
        mark.setAccessibilityElement(false)
        mark.image = image
        mark.working = working
        line.addSubview(mark)
        return next
    }

    func image(for chat: String, side: CGFloat, scale: CGFloat) -> NSImage? {
        let key = Key(chat: chat, look: DashboardLook(Theme.style), scale: scale, side: side)
        if let cached, cached.key == key { return cached.image }
        let renderer = ImageRenderer(content: DashboardAgentMark(id: chat, look: key.look, size: side))
        renderer.scale = scale
        guard let image = renderer.nsImage else { return nil }
        cached = (key, image)
        return image
    }
}

final class ChatAgentImage: NSImageView {
    var working = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard working else { return }
        layer?.removeAnimation(forKey: "twinkle")
        guard window != nil, Motion.moves else { return }
        wantsLayer = true
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 1 - ChatAgentMark.trackAlpha
        pulse.duration = ChatAgentMark.turnDuration / 2
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(pulse, forKey: "twinkle")
    }
}
