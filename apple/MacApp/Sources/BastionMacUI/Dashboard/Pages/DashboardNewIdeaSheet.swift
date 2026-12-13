import BastionKit
import SwiftUI

struct DashboardNewIdeaSheet: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    @ObservedObject var draft: DashboardNewIdea
    @FocusState private var focused: Bool

    var body: some View {
        let look = model.look
        let hosts = ideas.newIdeaHosts
        let refusal = draft.refusal(hosts)
        VStack(alignment: .leading, spacing: 14) {
            Label("New idea", systemImage: "lightbulb")
                .font(look.ui(16, .semibold)).foregroundStyle(look.strong)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                Text("Save to").foregroundStyle(look.soft)
                Menu {
                    ForEach(hosts) { host in
                        Button { if ideas.newIdeaHosts.contains(host) { draft.choose(host) } } label: {
                            Text(verbatim: host.name)
                        }
                    }
                } label: {
                    Text(verbatim: draft.host?.name ?? "Choose a Mac").lineLimit(1).truncationMode(.middle)
                }
                .accessibilityLabel("Save to")
                .accessibilityValue(draft.host?.name ?? "Choose a Mac")
                .accessibilityIdentifier("ideas.new.mac")
                .disabled(draft.sending || hosts.isEmpty)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Use the first line for the title. Add details below it.").foregroundStyle(look.soft)
                TextEditor(text: Binding(get: { draft.text }, set: { draft.edit($0) }))
                    .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.ink)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(8)
                    .frame(height: 180)
                    .background(look.wash, in: RoundedRectangle(cornerRadius: look.innerRadius))
                    .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(focused ? look.accent : look.hairline))
                    .disabled(draft.sending)
                    .accessibilityLabel("Idea title and details")
                    .accessibilityIdentifier("ideas.new.text")
            }
            if let problem = draft.problem {
                Text(verbatim: problem).foregroundStyle(look.amber).fixedSize(horizontal: false, vertical: true)
            }
            if let refusal {
                Text(verbatim: refusal).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ideas.new.validation")
            }
            HStack {
                Spacer()
                Button("Cancel") { ideas.cancelNewIdea(draft) }
                    .keyboardShortcut(.cancelAction)
                    .disabled(draft.sending)
                Button(draft.sending ? "Saving…" : "Save idea") { ideas.saveNewIdea(draft) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.sending || refusal != nil || draft.confirming)
                    .accessibilityIdentifier("ideas.new.save")
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .padding(22)
        .frame(width: DashboardBuildSheet.width)
        .background(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet))
        .interactiveDismissDisabled(draft.sending)
        .onAppear { focused = true }
        .accessibilityIdentifier("ideas.new.sheet")
        .alert("Save another idea?", isPresented: $draft.confirming) {
            Button("Keep editing", role: .cancel) {}
            Button("Save another idea") { ideas.saveNewIdea(draft, confirmed: true) }
        } message: {
            Text("The previous save may have succeeded. This will create a separate idea on \(draft.host?.name ?? "the selected Mac").")
        }
    }
}
