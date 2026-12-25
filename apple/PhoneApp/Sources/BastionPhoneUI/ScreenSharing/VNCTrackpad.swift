import CoreGraphics

/// Keep the pointer visible as the viewport changes, including when the
/// keyboard covers the bottom of the screen.
struct VNCTrackpad {
    let desktop: CGSize
    private(set) var point: CGPoint
    private(set) var zoom: CGFloat = 1

    init(width: Int, height: Int) {
        desktop = CGSize(width: width, height: height)
        point = CGPoint(x: width / 2, y: height / 2)
    }

    private func fit(_ view: CGSize) -> CGFloat {
        min(view.width / desktop.width, view.height / desktop.height)
    }

    func frame(in view: CGSize) -> CGRect {
        let scale = fit(view) * zoom
        func origin(_ visible: CGFloat, _ total: CGFloat, _ cursor: CGFloat) -> CGFloat {
            if visible >= total * scale { return (visible - total * scale) / 2 }
            return min(0, max(visible - total * scale, visible / 2 - cursor * scale))
        }
        return CGRect(x: origin(view.width, desktop.width, point.x),
                      y: origin(view.height, desktop.height, point.y),
                      width: desktop.width * scale, height: desktop.height * scale)
    }

    mutating func magnify(_ factor: CGFloat, in view: CGSize) {
        guard fit(view) > 0 else { return }
        zoom = max(1, min(zoom * factor, 1 / fit(view)))
    }

    mutating func resetZoom() { zoom = 1 }

    mutating func move(_ delta: CGPoint, in view: CGSize) {
        let scale = fit(view) * zoom
        guard scale > 0 else { return }
        point.x = min(desktop.width - 1, max(0, point.x + delta.x / scale))
        point.y = min(desktop.height - 1, max(0, point.y + delta.y / scale))
    }
}
