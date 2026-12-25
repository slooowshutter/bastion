import BastionKit
import SwiftUI

struct PhoneScreenButton: View {
    let mac: PhoneMachineRow
    let health: PhoneMachineHealth
    let model: PhoneModel
    let selection: PhoneMachineDetails.Selection
    let visible: @MainActor () -> Bool
    @State private var visit: Visit?

    struct Visit: Identifiable {
        let id = UUID()
        let selection: PhoneMachineDetails.Selection
        let address: String

        @MainActor init?(_ selection: PhoneMachineDetails.Selection, mac: PhoneMachineRow,
                         health: PhoneMachineHealth, model: PhoneModel) {
            guard model.presence.active, let live = health.detailsLink(mac), live.id == selection.link,
                  mac.machine == selection.machine, mac.address == selection.address,
                  model.connection(ofRecord: mac.id) === live.connection,
                  let address = VNC.address(live.host.record.endpoint) else { return nil }
            self.selection = selection
            self.address = address
        }
    }

    private var target: Visit? {
        guard visible() else { return nil }
        return Visit(selection, mac: mac, health: health, model: model)
    }

    var body: some View {
        if target != nil {
            Button {
                if visit == nil { visit = target }
            } label: {
                Label(ScreenSharing.title, systemImage: "rectangle.on.rectangle")
                    .frame(minHeight: PhoneTheme.Metric.tap)
            }
            .buttonStyle(PhonePlainStyle())
            .foregroundStyle(PhoneTheme.Color.accent)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .accessibilityLabel(Text(verbatim: "Screen Sharing with " + mac.machine.name))
            .accessibilityIdentifier("machines.screen.\(mac.id)")
            #if os(iOS)
            .fullScreenCover(item: $visit) { viewer($0) }
            #else
            .sheet(item: $visit) { viewer($0) }
            #endif
            .onChange(of: selection) { visit = nil }
        }
    }

    private func viewer(_ item: Visit) -> some View {
        PhoneScreenViewer(name: item.selection.machine.name, address: item.address) {
            guard visit?.id == item.id, let current = target else { return false }
            return current.selection == item.selection && current.address == item.address
        }
        .id(item.id)
    }
}
