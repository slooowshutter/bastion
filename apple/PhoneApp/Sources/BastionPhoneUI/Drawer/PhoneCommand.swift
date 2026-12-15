import SwiftUI

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer

private struct PhoneCommandOpenKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

extension EnvironmentValues {
    var phoneCommandOpen: (@MainActor @Sendable () -> Void)? {
        get { self[PhoneCommandOpenKey.self] }
        set { self[PhoneCommandOpenKey.self] = newValue }
    }
}

struct PhoneCommandButton: View {
    let id: String
    @Environment(\.phoneCommandOpen) private var open

    var body: some View {
        if let open {
            Button(action: open) {
                Image(systemName: "magnifyingglass")
                    .phoneFont(PhoneTheme.ChatsSheet.icon, .medium)
                    .foregroundStyle(C.text)
                    .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Search and commands")
            .accessibilityIdentifier(id)
        }
    }
}

struct PhoneCommandCard: View {
    @Environment(\.phoneCommandOpen) private var open

    var body: some View {
        if let open {
            Button(action: open) {
                HStack(spacing: PhoneTheme.Home.gap) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(C.accent)
                    Text("Search or run a command")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text("/").monospaced().accessibilityHidden(true)
                }
                .phoneFont(D.searchSize)
                .foregroundStyle(C.soft)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.vertical, D.workspaceVertical)
                .frame(minHeight: PhoneTheme.Home.rowHeight)
                .background(RoundedRectangle(cornerRadius: D.searchRadius).fill(C.surface))
                .overlay(RoundedRectangle(cornerRadius: D.searchRadius).stroke(C.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Search or run a command")
            .accessibilityIdentifier("home.commandCard")
            .padding(.top, PhoneTheme.Home.gap)
        }
    }
}

struct PhoneCommandOverlay: View {
    let values: PhoneDrawerValues
    let actions: PhoneDrawerActions
    let cancel: @MainActor () -> Void
    @State private var retired = false

    private var currentActions: PhoneDrawerActions {
        var current = actions
        current.canOpenPlaces = { !retired && actions.canOpenPlaces() }
        return current
    }

    private func close() {
        guard !retired else { return }
        retired = true
        cancel()
    }

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(.ultraThinMaterial)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            PhoneDrawer(values: values, actions: currentActions, cancelCommand: close)
                .environment(\.phoneDrawerVisible, true)
                .clipShape(RoundedRectangle(cornerRadius: PhoneTheme.Home.cardRadius))
                .padding(.horizontal, D.side)
                .padding(.vertical, D.rowInset)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .onChange(of: values.place) { close() }
        .onDisappear { retired = true }
    }
}
