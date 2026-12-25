#if os(iOS)
import SwiftUI
import UIKit

struct PhoneScreenInput: UIViewRepresentable {
    @Binding var keyboard: Bool
    var move: (CGPoint, Bool) -> Void
    var buttons: (UInt8) -> Void
    var click: (UInt8) -> Void
    var pinch: (CGFloat) -> Void
    var type: (String) -> Void

    func makeUIView(context: Context) -> Pad { Pad(self) }

    func updateUIView(_ pad: Pad, context: Context) {
        pad.input = self
        if keyboard && !pad.isFirstResponder {
            pad.becomeFirstResponder()
        } else if !keyboard && pad.isFirstResponder {
            _ = pad.resignFirstResponder()
        }
    }

    final class Pad: UIView, UIKeyInput {
        var input: PhoneScreenInput
        private var scroll: CGFloat = 0

        init(_ input: PhoneScreenInput) {
            self.input = input
            super.init(frame: .zero)
            isMultipleTouchEnabled = true
            let pan = UIPanGestureRecognizer(target: self, action: #selector(movePointer))
            pan.maximumNumberOfTouches = 1
            let wheel = UIPanGestureRecognizer(target: self, action: #selector(wheel))
            wheel.minimumNumberOfTouches = 2
            let right = UITapGestureRecognizer(target: self, action: #selector(secondary))
            right.numberOfTouchesRequired = 2
            let tap = UITapGestureRecognizer(target: self, action: #selector(primary))
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(magnify))
            let drag = UILongPressGestureRecognizer(target: self, action: #selector(drag))
            for gesture in [pan, wheel, right, tap, pinch, drag] { addGestureRecognizer(gesture) }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        @objc private func primary() { input.click(1) }
        @objc private func secondary() { input.click(4) }

        @objc private func movePointer(_ gesture: UIPanGestureRecognizer) {
            input.move(gesture.translation(in: self), false)
            gesture.setTranslation(.zero, in: self)
        }

        private var previous = CGPoint.zero
        @objc private func drag(_ gesture: UILongPressGestureRecognizer) {
            let here = gesture.location(in: self)
            switch gesture.state {
            case .began:
                input.buttons(1)
                UISelectionFeedbackGenerator().selectionChanged()
            case .changed:
                input.move(CGPoint(x: here.x - previous.x, y: here.y - previous.y), true)
            case .ended, .cancelled, .failed:
                input.buttons(0)
            default: break
            }
            previous = here
        }

        @objc private func magnify(_ gesture: UIPinchGestureRecognizer) {
            input.pinch(gesture.scale)
            gesture.scale = 1
        }

        @objc private func wheel(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began { scroll = 0 }
            scroll += gesture.translation(in: self).y
            gesture.setTranslation(.zero, in: self)
            let line = UIFont.preferredFont(forTextStyle: .body).lineHeight
            while abs(scroll) >= line {
                input.click(scroll > 0 ? 8 : 16)
                scroll += scroll > 0 ? -line : line
            }
        }

        override var canBecomeFirstResponder: Bool { true }
        var hasText: Bool { true }
        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var spellCheckingType: UITextSpellCheckingType = .no
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
        func insertText(_ text: String) { input.type(text) }
        func deleteBackward() { input.type("\u{8}") }

        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned && input.keyboard { input.keyboard = false }
            return resigned
        }
    }
}
#endif
