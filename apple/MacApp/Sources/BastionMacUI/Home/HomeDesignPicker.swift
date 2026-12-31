#if DEBUG
import SwiftUI

/// A development-only overlay outside the scrolling page. Drag the grip to move it.
struct HomeDesignPicker: View {
    @Binding var design: HomeDesign
    let viewport: CGSize
    @State private var offset = NSSizeFromString(UserDefaults.standard.string(forKey: "home.switcherPos") ?? "")
    @GestureState private var drag = CGSize.zero
    @FocusState private var focused: Bool
    private let width: CGFloat = 200
    private let inset = QuietHomeMetrics.top

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", label: "Previous dashboard", step: -1)
            Image(systemName: "circle.grid.2x3.fill")
                .foregroundStyle(.secondary)
                .frame(width: SidebarMetrics.iconBox, height: Quiet.bar)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: Quiet.dot, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        offset = clamped(value.translation)
                        UserDefaults.standard.set(NSStringFromSize(offset), forKey: "home.switcherPos")
                    })
                .help("Drag to move the layout picker")
            Menu {
                Picker("Dashboard layout", selection: $design) {
                    ForEach(HomeDesign.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }
            } label: {
                Text(design.rawValue).lineLimit(1).frame(maxWidth: .infinity)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            arrow("chevron.right", label: "Next dashboard", step: 1)
        }
        .frame(width: width, height: Quiet.bar)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.14)))
        .shadow(color: Color(SettingsMetrics.black, alpha: 0.18), radius: QuietHomeMetrics.inset)
        .focusable()
        .focused($focused)
        .onKeyPress(.leftArrow) { design = design.step(-1); return .handled }
        .onKeyPress(.rightArrow) { design = design.step(1); return .handled }
        .offset(clamped(drag))
        .padding(inset)
        .accessibilityIdentifier("home.design")
    }

    private func arrow(_ icon: String, label: String, step: Int) -> some View {
        Button {
            design = design.step(step)
            focused = true
        } label: {
            Image(systemName: icon).frame(width: Quiet.bar, height: Quiet.bar).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func clamped(_ translation: CGSize) -> CGSize {
        CGSize(width: min(0, max(width + 2 * inset - viewport.width, offset.width + translation.width)),
               height: min(0, max(Quiet.bar + 2 * inset - viewport.height, offset.height + translation.height)))
    }
}
#endif
