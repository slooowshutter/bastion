import SwiftUI

@MainActor struct PhoneHomePages: View {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let open: @MainActor () -> Void
    }

    // A native menu can retain a button after its Dashboard has been covered and revealed again.
    @MainActor final class Visit {
        private var current = true

        func retire() { current = false }

        func choose(_ entry: Entry, available: @MainActor () -> Bool, interacted: @MainActor () -> Void) {
            guard current && available() else { return }
            retire()
            interacted()
            entry.open()
        }
    }

    let entries: [Entry]
    let owner: ObjectIdentifier?
    let available: @MainActor () -> Bool
    let interacted: @MainActor () -> Void
    @State private var visit = Visit()

    var body: some View {
        let enabled = available()
        let displayed = visit
        Menu {
            ForEach(entries) { entry in
                Button(entry.title) {
                    displayed.choose(entry, available: available) {
                        // An open handler may decline without covering Home.
                        renew()
                        interacted()
                    }
                }
                .accessibilityIdentifier("home.pages." + entry.id)
            }
        } label: {
            HStack {
                Text("Pages")
                Image(systemName: "chevron.down")
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("Pages")
        .accessibilityIdentifier("home.pages")
        .disabled(!enabled)
        .onChange(of: enabled) { renew() }
        .onChange(of: owner) { renew() }
        .onChange(of: entries.map(\.id)) { renew() }
        .onDisappear { renew() }
    }

    private func renew() {
        visit.retire()
        visit = Visit()
    }
}
