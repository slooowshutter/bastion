import AppKit
import QuartzCore

// Part 22, card A2205 (CONTRACTS-22.md 5.1 rule 9). The hover of the Sidebar, after X's developer console
// (v11-sidebar.tsx 67-73, 207-262): one background for the whole list that slides from row to row, and fades in on
// the row where the pointer arrives instead of flying in from the last one; the row's name shrinks to 97 percent
// toward its own end and its icon grows to 104 percent. With less motion (the owner's or the Mac's, `Motion`), the
// background jumps and nothing grows.

/// The one background of the hover, behind every row of the list. It draws its own layer, so it slides as a spring
/// with no bounce, as the web's `motion.div`; the view covers the whole list and is never flipped, so the layer's
/// place is plain arithmetic.
@MainActor
final class SidebarSlab: NSView {
    private let shape = CALayer()
    /// Where it stands, in the list's coordinates (y from the top), while it shows or fades out.
    private(set) var target: NSRect?
    /// True while it shows.
    private(set) var isOn = false

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(SidebarID.hover)
        wantsLayer = true
        shape.opacity = 0
        shape.cornerRadius = SidebarMetrics.slabRadius
        layer?.addSublayer(shape)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarSlab is made in code")
    }

    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func applyColors() {
        shape.backgroundColor = SidebarColors.tint.cgColor
    }

    /// The layer's frame for `rect`, given from the top.
    private func layerFrame(_ rect: NSRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Comes to `rect`: it slides there from the row it was on, or, when it was off, stands there at once and fades
    /// in. `moves` false: it is there at once.
    func show(_ rect: NSRect, moves: Bool) {
        let slides = isOn && moves
        let frame = layerFrame(rect)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = shape.presentation() ?? shape
        let fromPosition = from.position
        let fromBounds = from.bounds
        let fromOpacity = from.opacity
        shape.frame = frame
        shape.opacity = 1
        if slides {
            shape.add(spring("position", from: fromPosition, to: shape.position), forKey: "position")
            shape.add(spring("bounds", from: fromBounds, to: shape.bounds), forKey: "bounds")
        } else {
            shape.removeAnimation(forKey: "position")
            shape.removeAnimation(forKey: "bounds")
        }
        fade(from: fromOpacity, to: 1, moves: moves)
        CATransaction.commit()
        isOn = true
        target = rect
    }

    /// Fades out where it stands.
    func hide(moves: Bool) {
        guard isOn else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fromOpacity = (shape.presentation() ?? shape).opacity
        shape.opacity = 0
        fade(from: fromOpacity, to: 0, moves: moves)
        CATransaction.commit()
        isOn = false
    }

    /// The list changed under it: it keeps its row, at once (`rect`, or where it stood).
    func place(_ rect: NSRect? = nil) {
        if let rect { target = rect }
        guard let target else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.removeAnimation(forKey: "position")
        shape.removeAnimation(forKey: "bounds")
        shape.frame = layerFrame(target)
        CATransaction.commit()
    }

    /// The names of the animations that run now, for tests.
    var running: [String] { shape.animationKeys() ?? [] }

    private func spring(_ key: String, from: Any, to: Any) -> CAAnimation {
        let animation = CASpringAnimation(perceptualDuration: SidebarMetrics.slideTime, bounce: 0)
        animation.keyPath = key
        animation.fromValue = from
        animation.toValue = to
        animation.duration = animation.settlingDuration
        return animation
    }

    private func fade(from: Float, to: Float, moves: Bool) {
        guard moves, from != to else {
            shape.removeAnimation(forKey: "opacity")
            return
        }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = SidebarMetrics.fadeTime
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        shape.add(animation, forKey: "opacity")
    }
}

/// The scale of a row's name and icon under the pointer.
@MainActor
enum SidebarScale {
    /// `view` at `scale` about the point at `anchor` of its bounds (shares: `(1, 0.5)` is the middle of its right
    /// edge), over `time`, `ease-out`; at once when `animated` is false. A layout that put the view's layer back is
    /// undone at once.
    static func set(_ view: NSView, _ scale: CGFloat, anchor: CGPoint, time: CFTimeInterval, animated: Bool) {
        guard let layer = view.layer else { return }
        let size = layer.bounds.size
        // The layer scales about its own anchor point: move the result so that `anchor` stays in place.
        let x = (1 - scale) * (anchor.x - layer.anchorPoint.x) * size.width
        let y = (1 - scale) * (anchor.y - layer.anchorPoint.y) * size.height
        let target = CATransform3DConcat(CATransform3DMakeScale(scale, scale, 1), CATransform3DMakeTranslation(x, y, 0))
        guard !CATransform3DEqualToTransform(layer.transform, target) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = (layer.presentation() ?? layer).transform
        layer.transform = target
        if animated {
            let animation = CABasicAnimation(keyPath: "transform")
            animation.fromValue = NSValue(caTransform3D: from)
            animation.toValue = NSValue(caTransform3D: target)
            animation.duration = time
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0, 0, 0.2, 1)
            layer.add(animation, forKey: "scale")
        } else {
            layer.removeAnimation(forKey: "scale")
        }
        CATransaction.commit()
    }

    /// The scale of a row's name: 97 percent under the pointer, 95 while pressed, else 1; always 1 with less
    /// motion.
    static func name(hovered: Bool, pressed: Bool, moves: Bool) -> CGFloat {
        guard moves else { return 1 }
        return pressed ? SidebarMetrics.shrinkPressed : hovered ? SidebarMetrics.shrink : 1
    }

    /// The scale of a row's icon: 104 percent under the pointer, 96 while pressed, else 1; always 1 with less motion.
    static func icon(hovered: Bool, pressed: Bool, moves: Bool) -> CGFloat {
        guard moves else { return 1 }
        return pressed ? SidebarMetrics.growPressed : hovered ? SidebarMetrics.grow : 1
    }
}
