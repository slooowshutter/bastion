import SwiftUI

struct DashboardQuickIdea: View {
    @ObservedObject var ideas: DashboardIdeas
    @ObservedObject var draft: DashboardNewIdea
    let visit: Int
    let placement: UUID?
    let look: DashboardLook
    @FocusState private var focused: Bool

    func save(confirmed: Bool = false) {
        guard ideas.placement == placement else { return }
        ideas.saveQuickIdea(draft, in: visit, confirmed: confirmed)
    }

    var body: some View {
        let hosts = ideas.newIdeaHosts
        let refusal = draft.refusal(hosts)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb")
                    .foregroundStyle(look.muted)
                    .accessibilityHidden(true)
                TextField("Type an idea", text: Binding(get: { draft.text }, set: { draft.edit($0) }))
                    .textFieldStyle(.plain)
                    .foregroundStyle(look.strong)
                    .focused($focused)
                    .onSubmit { save() }
                    .accessibilityIdentifier("ideas.quick.text")
                Menu {
                    ForEach(hosts) { host in
                        Button {
                            if ideas.newIdeaHosts.contains(host) { draft.choose(host) }
                        } label: {
                            Text(verbatim: host.name)
                        }
                    }
                } label: {
                    Text(verbatim: draft.host?.name ?? "Choose a Mac")
                        .lineLimit(1).truncationMode(.middle)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 160)
                .disabled(hosts.isEmpty)
                .accessibilityLabel("Save to")
                .accessibilityValue(draft.host?.name ?? "Choose a Mac")
                .accessibilityIdentifier("ideas.quick.mac")
                Button { save() } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(refusal == nil ? look.strong : look.muted)
                }
                .buttonStyle(.plain)
                .disabled(refusal != nil || draft.confirming)
                .accessibilityLabel("Save idea now")
                .accessibilityIdentifier("ideas.quick.save")
                .help("Save idea (Return)")
            }
            .disabled(draft.sending || ideas.newIdea != nil)
            .padding(.horizontal, 10)
            .frame(height: DashboardMetrics.filterHeight + 4)
            .background(RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius).fill(focused ? look.card : look.wash))
            .overlay(
                RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius)
                    .strokeBorder(focused ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            if draft.sending {
                Text("Saving…").foregroundStyle(look.soft)
            } else if draft.confirming {
                Text("The previous save may have succeeded. Saving now will create a separate idea.")
                    .foregroundStyle(look.amber)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Keep editing") { draft.confirming = false }
                    Button("Save another idea") { save(confirmed: true) }
                        .disabled(refusal != nil)
                }
            } else {
                if let problem = draft.problem {
                    Text(verbatim: problem).foregroundStyle(look.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let refusal, hosts.isEmpty || !draft.text.isEmpty || draft.host.map({ !hosts.contains($0) }) == true {
                    Text(verbatim: refusal).foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ideas.quick.validation")
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
    }
}
