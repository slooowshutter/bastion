import BastionKit
import SwiftUI

private typealias X = PhoneTheme.X
private typealias C = PhoneTheme.Color

/// A swipe belongs to the pairing and workspace it started on. A replacement gets a new gesture.
struct PhoneDrawerSwipeTarget: Hashable {
    let key: PhoneGitKey
    let host: String?
    let epoch: UInt32?
    let connection: ObjectIdentifier
    let project: String
    let created: Int
    let name: String
    let branch: String
    let pinned: Bool
    let pin: PhoneDrawerPin?
    let archive: PhoneArchiveTarget?

    init?(_ row: PhoneDrawerRow, on source: PhoneDrawerGroups?, pinned: Bool, pin: PhoneDrawerPin? = nil) {
        guard let source, source.recordID == row.recordID, let connection = source.connectionID,
            row.menu?.ready == true, !row.recordID.isEmpty, !row.workspace.id.isEmpty, !row.projectID.isEmpty
        else { return nil }
        key = PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id)
        host = source.hostID
        epoch = source.epoch
        self.connection = connection
        project = row.projectID
        created = row.workspace.created
        name = row.workspace.name
        branch = row.workspace.branch
        self.pinned = pinned
        self.pin = pin
        archive = row.archive
    }
}

/// A flick can reveal a button. Only actual travel can invoke it.
struct PhoneDrawerSwipe {
    enum End: Equatable { case close, leading, trailing, pin, preview }

    private(set) var offset: CGFloat = 0
    private var start: CGFloat?

    mutating func drag(_ translation: CGFloat, width: CGFloat, archive: Bool) {
        if start == nil { start = offset }
        let wanted = (start ?? 0) + translation
        offset = min(width, max(archive ? -width : -X.swipeButton, wanted))
    }

    func full(width: CGFloat, archive: Bool) -> Bool {
        width > 0 && (offset > 0 || archive) && abs(offset) > max(X.swipeButton * 1.6, width * X.swipeFull)
    }

    func end(velocity: CGFloat, width: CGFloat, archive: Bool) -> End {
        guard start != nil else { return .close }
        if full(width: width, archive: archive) { return offset > 0 ? .pin : .preview }
        let projected = offset + velocity * X.swipeFlick
        if offset > 0 && projected > X.swipeButton / 2 { return .leading }
        if offset < 0 && projected < -X.swipeButton / 2 { return .trailing }
        return .close
    }

    mutating func settle(_ end: End, archive: Bool) {
        start = nil
        switch end {
        case .leading: offset = X.swipeButton
        case .trailing: offset = archive ? -2 * X.swipeButton : -X.swipeButton
        default: offset = 0
        }
    }
}

/// The shell also sees horizontal drags. Only visible workspace faces own them.
struct PhoneDrawerSwipeFrames: PreferenceKey {
    static let space = "drawer.swipe"
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

private struct PhoneDrawerVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var phoneDrawerVisible: Bool {
        get { self[PhoneDrawerVisibleKey.self] }
        set { self[PhoneDrawerVisibleKey.self] = newValue }
    }
}

extension View {
    @MainActor @ViewBuilder
    func workspaceSwipes<Items: View>(
        _ row: PhoneDrawerRow, source: PhoneDrawerGroups?, pinned: Bool, pin: PhoneDrawerPin?, open: Binding<PhoneDrawerSwipeTarget?>,
        perform: @escaping @MainActor (PhoneWorkspaceMenu.Action, PhoneDrawerRow, PhoneDrawerGroups) -> Void,
        @ViewBuilder items: () -> Items
    ) -> some View {
        if let source, let target = PhoneDrawerSwipeTarget(row, on: source, pinned: pinned, pin: pin) {
            modifier(PhoneDrawerSwipeRow(target: target, open: open, perform: { perform($0, row, source) }, items: items))
                .id(target)
        } else {
            self
        }
    }
}

private struct PhoneDrawerSwipeRow<Items: View>: ViewModifier {
    let target: PhoneDrawerSwipeTarget
    @Binding var open: PhoneDrawerSwipeTarget?
    let perform: @MainActor (PhoneWorkspaceMenu.Action) -> Void
    @ViewBuilder var items: Items

    @State private var swipe = PhoneDrawerSwipe()
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var archive: Bool { target.archive != nil }
    private var full: Bool { swipe.full(width: width, archive: archive) }

    func body(content: Content) -> some View {
        content
            .background(C.drawer)
            .offset(x: swipe.offset)
            .overlay {
                if swipe.offset != 0 {
                    Color.clear.contentShape(Rectangle()).offset(x: swipe.offset)
                        .onTapGesture { settle(.close) }
                        .accessibilityHidden(true)
                }
            }
            .background {
                HStack(spacing: 0) {
                    if swipe.offset > 0 {
                        Button { settle(.pin) } label: {
                            label(target.pinned ? "Unpin" : "Pin", symbol: target.pinned ? "pin.slash" : "pin")
                                .frame(width: swipe.offset, alignment: full ? .trailing : .leading)
                                .background(C.amber)
                        }
                        .accessibilityIdentifier("drawer.swipe.pin")
                    }
                    Spacer(minLength: 0)
                    if swipe.offset < 0 {
                        if !full {
                            Menu { items } label: { label("More", symbol: "ellipsis").background(C.mute) }
                                .menuStyle(.button)
                                .accessibilityIdentifier("drawer.swipe.more")
                        }
                        if archive {
                            Button { settle(.preview) } label: {
                                label("Archive", symbol: "archivebox")
                                    .frame(width: full ? -swipe.offset : X.swipeButton, alignment: .leading)
                                    .background(C.accent)
                            }
                            .accessibilityIdentifier("drawer.swipe.archive")
                        }
                    }
                }
                .buttonStyle(PhonePlainStyle())
            }
            .clipShape(RoundedRectangle(cornerRadius: PhoneTheme.Drawer.rowRadius, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .named(PhoneDrawerSwipeFrames.space))
                    let viewport = proxy.bounds(of: .scrollView)?.offsetBy(dx: frame.minX, dy: frame.minY)
                    let visible = viewport.map { frame.intersection($0) } ?? frame
                    Color.clear.preference(key: PhoneDrawerSwipeFrames.self, value: visible.isEmpty ? [] : [visible])
                }
                .allowsHitTesting(false)
            }
            .modifier(XSwipeGesture(changed: { distance in
                if open != target { open = target }
                swipe.drag(distance, width: width, archive: archive)
            }, ended: { distance, velocity in
                guard open == target else { settle(.close); return }
                swipe.drag(distance, width: width, archive: archive)
                settle(swipe.end(velocity: velocity, width: width, archive: archive))
            }, cancelled: { settle(.close) }))
            .sensoryFeedback(.impact(weight: .medium), trigger: full) { _, now in now }
            .onChange(of: open) { _, now in
                if now != target && swipe.offset != 0 { settle(.close) }
            }
    }

    private func settle(_ end: PhoneDrawerSwipe.End) {
        withAnimation(reduceMotion ? nil : .spring) { swipe.settle(end, archive: archive) }
        guard open == target else { return }
        if swipe.offset == 0 { open = nil }
        switch end {
        case .pin: perform(.pin(!target.pinned))
        case .preview where archive: perform(.archive)
        default: break
        }
    }

    private func label(_ name: String, symbol: String) -> some View {
        VStack(spacing: X.swipeLabelGap) {
            Image(systemName: symbol).phoneFont(X.swipeIcon, .semibold)
            Text(name).phoneFont(X.swipeSize, .semibold).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(C.bg)
        .frame(width: X.swipeButton)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}
