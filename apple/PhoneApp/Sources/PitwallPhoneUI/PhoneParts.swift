import SwiftUI

#if os(iOS)
import UIKit
#endif

// Small parts that the three screens share, and the helpers that differ
// between the phone and the Mac (the package builds for both).

private typealias Metric = PhoneTheme.Metric

// MARK: Environment

private struct PhoneStillPictureKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while a picture is drawn: a working dot is then at full strength.
    var phoneStillPicture: Bool {
        get { self[PhoneStillPictureKey.self] }
        set { self[PhoneStillPictureKey.self] = newValue }
    }
}

// MARK: Dot

/// A dot of a state or of a machine. A working dot pulses between 100 and 35
/// percent, 1.6 seconds for one round (SHEET.md "Motion").
struct PhoneDot: View {
    var color: Color
    var size: CGFloat
    var pulses = false

    @Environment(\.phoneStillPicture) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var faded = false

    private var animates: Bool { pulses && !still && !reduceMotion }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(animates && faded ? Metric.pulseLow : 1)
            .animation(
                animates ? .easeInOut(duration: Metric.pulseRound / 2).repeatForever(autoreverses: true) : nil,
                value: faded
            )
            // The pulse starts and stops when the state changes after the dot
            // appeared.
            .onAppear { faded = animates }
            .onChange(of: animates) { faded = animates }
            .accessibilityHidden(true)
    }
}

// MARK: Lines

/// A thin line across the width.
struct PhoneHairline: View {
    var color: Color = PhoneTheme.Color.line

    var body: some View {
        Rectangle().fill(color).frame(height: Metric.hairline)
    }
}

// MARK: Row of tabs

/// A row of tabs that scrolls sideways. When the tabs are wider than the
/// screen, the last 24 points at the right fade into `bg`; when they fit,
/// nothing fades. The row is `minHeight` high at least and grows with its
/// tabs, which keep `vertical` points over and under them.
struct PhoneTabsRow<Content: View>: View {
    var minHeight: CGFloat
    var vertical: CGFloat
    @ViewBuilder var content: Content

    @State private var contentWidth: CGFloat = 0
    @State private var rowWidth: CGFloat = 0

    private var overflows: Bool { contentWidth > rowWidth + 0.5 }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content
                .padding(.vertical, vertical)
                .frame(minHeight: minHeight)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { contentWidth = proxy.size.width }
                            .onChange(of: proxy.size.width) { contentWidth = proxy.size.width }
                    }
                )
                // Room for the last tab to scroll clear of the fade.
                .padding(.trailing, Metric.tabsFade)
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { rowWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { rowWidth = proxy.size.width }
            }
        )
        .overlay(alignment: .trailing) {
            if overflows {
                LinearGradient(
                    colors: [PhoneTheme.Color.bg.opacity(0), PhoneTheme.Color.bg], startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: Metric.tabsFade)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { PhoneHairline() }
    }
}

// MARK: Touch

private struct TapTarget: ViewModifier {
    var width: CGFloat?
    var height: CGFloat?

    func body(content: Content) -> some View {
        // The hit area grows to 44 points, the layout stays as drawn.
        let across = max(0, (Metric.tap - (width ?? Metric.tap)) / 2)
        let down = max(0, (Metric.tap - (height ?? Metric.tap)) / 2)
        content
            .padding(.horizontal, across)
            .padding(.vertical, down)
            .contentShape(Rectangle())
            .padding(.horizontal, -across)
            .padding(.vertical, -down)
    }
}

extension View {
    /// Gives a control that is drawn `width` by `height` points (a side that
    /// is `nil` is already wide enough) a touch area of at least 44 by 44.
    func tapTarget(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        modifier(TapTarget(width: width, height: height))
    }
}

/// A button with no style of the system: the look is the view's own.
struct PhonePlainStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? Metric.pressed : 1)
    }
}

// MARK: Parts of a head

/// The back button of a head: `chevron.left`, with a touch area of 44 by 44.
struct PhoneBackButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .phoneFont(PhoneTheme.Head.backIcon, .semibold)
                .foregroundStyle(PhoneTheme.Color.soft)
                .frame(minWidth: Metric.tap, minHeight: Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Back")
        .accessibilityIdentifier("back")
    }
}

/// A dot in the color of a machine and the name of it. The name wraps when
/// there is no room, and does not give the room away by itself: the caller
/// says where it gives way.
struct PhoneMachineName: View {
    var machine: PhoneMachine
    var size: CGFloat
    var dot: CGFloat
    var gap: CGFloat
    var weight: Font.Weight = .regular
    var color: Color

    var body: some View {
        HStack(spacing: gap) {
            PhoneDot(color: machine.color, size: dot)
            Text(machine.name)
                .phoneFont(size, weight)
                .foregroundStyle(color)
        }
    }
}

// MARK: Differences of the phone and the Mac

extension View {
    /// The screens draw their own head: no bar of the system. On the Mac
    /// there is no navigation bar.
    func phoneHidesNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
        #else
        self
        #endif
    }

    /// A field that nobody sees and that takes the keyboard: the keyboard
    /// corrects nothing and capitalizes nothing in it.
    func phoneRawTextInput() -> some View {
        #if os(iOS)
        autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }

    /// The swipe from the left edge goes back, although the bar is hidden.
    func phoneKeepsSwipeBack() -> some View {
        #if os(iOS)
        background(PhoneSwipeBack().frame(width: 0, height: 0))
        #else
        self
        #endif
    }
}

#if os(iOS)
/// A hidden bar takes the swipe back from the stack. This gives it back.
/// Every screen of the stack has the helper, and the delegate is one object
/// that lives for the whole program: the recognizer holds its delegate weakly,
/// and a screen that is popped must not leave it without one.
private struct PhoneSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ controller: Holder, context: Context) {}

    final class Holder: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = PhoneSwipeBackDelegate.shared
        }
    }
}

@MainActor
private final class PhoneSwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = PhoneSwipeBackDelegate()

    /// The swipe starts only above the first screen, and not while a screen
    /// is moving in or out.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // The view of the recognizer is the view of the stack; its next
        // responder is the stack.
        var responder: UIResponder? = gestureRecognizer.view
        while let current = responder, !(current is UINavigationController) { responder = current.next }
        guard let stack = responder as? UINavigationController else { return false }
        return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
    }
}
#endif
