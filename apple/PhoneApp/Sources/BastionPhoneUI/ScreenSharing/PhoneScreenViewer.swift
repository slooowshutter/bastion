import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias M = PhoneTheme.Metric

struct PhoneScreenViewer: View {
    let name: String
    let address: String
    let current: @MainActor () -> Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var session = PhoneScreenSession()
    @State private var password = ""

    private var active: Bool { phase == .active && current() }

    private func close() {
        password = ""
        session.stop()
        dismiss()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(name, systemImage: "desktopcomputer")
                    .font(.headline).lineLimit(1)
                Spacer()
                Button(session.started ? "Disconnect" : "Cancel", action: close)
                    .foregroundStyle(session.started ? C.del : C.accent)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("machines.screen.close")
            }
            .padding(.horizontal, M.side)
            Divider()
            if active, let image = session.image {
                PhoneScreenDesktop(image: image) { data in
                    if active, session.image?.width == image.width, session.image?.height == image.height {
                        session.input(data)
                    }
                }
                .id([image.width, image.height])
            } else if session.started {
                Spacer()
                ProgressView("Connecting to \(name)…")
                Spacer()
            } else {
                login
            }
        }
        .foregroundStyle(C.text)
        .background(C.bg.ignoresSafeArea())
        .privacySensitive()
        .onChange(of: active, initial: true) { if !active { close() } }
        .onDisappear {
            password = ""
            session.stop()
        }
    }

    private var login: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: M.side) {
                Text(ScreenSharing.title).font(.title2.bold())
                Label(address, systemImage: "network").font(.subheadline.monospaced()).foregroundStyle(C.soft)
                SecureField("VNC password", text: $password)
                    .textFieldStyle(.plain)
                    .padding(M.cardInside)
                    .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
                    .accessibilityIdentifier("machines.screen.password")
                    .onSubmit { connect() }
                if !password.isEmpty && !VNC.accepts(password) {
                    Text("VNC accepts up to eight bytes. Check the password set on your Mac.")
                        .font(.footnote).foregroundStyle(C.del)
                } else if let problem = session.problem {
                    Text(verbatim: problem).foregroundStyle(C.del).font(.callout)
                        .accessibilityIdentifier("machines.screen.problem")
                }
                Button(action: connect) {
                    Text("Connect").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: M.tap)
                }
                .buttonStyle(.borderedProminent)
                .tint(C.accent)
                .disabled(!active || !VNC.accepts(password))
                .accessibilityIdentifier("machines.screen.connect")
                Text("Bastion won’t save this password. Leaving the app disconnects the screen.")
                    .font(.footnote).foregroundStyle(C.soft)
                Divider()
                Text("Set up your Mac").font(.headline)
                Text("In System Settings → General → Sharing, turn on Screen Sharing. Click its info button, allow VNC viewers to control the screen with a password, and set a separate password.")
                Text("Use a trusted network. This setting also allows VNC connections from other devices that can reach your Mac.")
                    .foregroundStyle(C.soft)
            }
            .font(.callout)
            .padding(M.side)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func connect() {
        guard active, !session.started, VNC.accepts(password) else { return }
        session.connect(to: address, password: password)
        password = ""
    }
}

private struct PhoneScreenDesktop: View {
    let image: CGImage
    let send: @MainActor (Data) -> Void
    @State private var pad: VNCTrackpad
    @State private var keyboard = false
    @State private var command = false
    @State private var help = false

    init(image: CGImage, send: @escaping @MainActor (Data) -> Void) {
        self.image = image
        self.send = send
        _pad = State(initialValue: VNCTrackpad(width: image.width, height: image.height))
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let size = proxy.size
                let frame = pad.frame(in: size)
                let scale = frame.width / pad.desktop.width
                let x = frame.minX + pad.point.x * scale
                let y = frame.minY + pad.point.y * scale
                ZStack(alignment: .topLeading) {
                    C.sunk
                    if !keyboard, pad.zoom == 1, frame.minY >= M.tap {
                        ViewThatFits(in: .vertical) {
                            VStack(spacing: PhoneTheme.Head.gap) {
                                Label("Slide to move · Tap to click", systemImage: "hand.draw")
                                    .font(.subheadline.weight(.medium))
                                Text("Pinch to zoom · Scroll with two fingers")
                                    .font(.footnote)
                            }
                            .multilineTextAlignment(.center)
                            .foregroundStyle(C.soft)
                            .padding(.horizontal, M.side)
                            Color.clear
                        }
                        .frame(width: size.width, height: frame.minY)
                        .offset(y: frame.maxY)
                    }
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                    Image(systemName: "cursorarrow")
                        .font(.title2).foregroundStyle(.white).shadow(color: .black, radius: M.hairline)
                        .visualEffect { effect, glyph in
                            effect.scaleEffect(x: x + glyph.size.width > size.width ? -1 : 1,
                                               y: y + glyph.size.height > size.height ? -1 : 1, anchor: .topLeading)
                        }
                        .offset(x: x, y: y)
                    #if os(iOS)
                    PhoneScreenInput(keyboard: $keyboard, move: { delta, drag in
                        pad.move(delta, in: size)
                        send(VNC.pointer(at: pad.point, buttons: drag ? 1 : 0))
                    }, buttons: { send(VNC.pointer(at: pad.point, buttons: $0)) },
                    click: { send(VNC.click(at: pad.point, buttons: $0)) },
                    pinch: { pad.magnify($0, in: size) }, type: { text in
                        send(VNC.text(text, command: command))
                        command = false
                    })
                    .frame(width: size.width, height: size.height)
                    #endif
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipped()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Remote trackpad")
                .accessibilityHint("Slide one finger to move the pointer. Tap to click.")
                .accessibilityAction { send(VNC.click(at: pad.point, buttons: 1)) }
                .accessibilityAction(named: "Right click") { send(VNC.click(at: pad.point, buttons: 4)) }
            }
            .onChange(of: keyboard) { if !keyboard { command = false } }
            if keyboard { keys }
            HStack {
                Button { keyboard.toggle() } label: {
                    Label(keyboard ? "Hide" : "Keyboard", systemImage: keyboard ? "keyboard.chevron.compact.down" : "keyboard")
                        .frame(minHeight: M.tap)
                }
                Spacer()
                Button("Fit") { pad.resetZoom() }
                    .frame(minWidth: M.tap, minHeight: M.tap)
                    .disabled(pad.zoom == 1)
                Button { help.toggle() } label: {
                    Image(systemName: "questionmark.circle").frame(minWidth: M.tap, minHeight: M.tap)
                }
                .accessibilityLabel("Trackpad gestures")
                .popover(isPresented: $help) {
                    VStack(alignment: .leading, spacing: M.cardInside) {
                        Text("Use the whole screen as a trackpad").font(.headline)
                        Text("Slide to move the pointer. Tap to click, or tap twice to double-click.")
                        Text("Touch and hold, then slide to drag.")
                        Text("Use two fingers to scroll or tap with two fingers to right-click.")
                        Text("Pinch to zoom around the pointer. Tap Fit to see the whole desktop.")
                        Text("Tap ⌘ before a key to send a Mac shortcut.")
                    }
                    .font(.callout)
                    .padding(M.side)
                    .presentationCompactAdaptation(.popover)
                }
            }
            .padding(.horizontal, M.side)
            .tint(C.accent)
        }
    }

    private var keys: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PhoneTheme.Head.gap) {
                Button { command.toggle() } label: {
                    Image(systemName: "command").frame(minWidth: M.tap, minHeight: M.tap)
                        .background(command ? C.accentSoft : C.surface, in: Capsule())
                }
                .accessibilityLabel("Command for next key")
                .accessibilityAddTraits(command ? .isSelected : [])
                key("Esc", 0xff1b)
                key("Tab", 0xff09)
                key("←", 0xff51)
                key("↑", 0xff52)
                key("↓", 0xff54)
                key("→", 0xff53)
            }
            .padding(.horizontal, M.side)
        }
        .buttonStyle(.plain)
    }

    private func key(_ title: String, _ symbol: UInt32) -> some View {
        Button {
            send(VNC.key(symbol, command: command))
            command = false
        } label: {
            Text(title).frame(minWidth: M.tap, minHeight: M.tap)
        }
    }
}
