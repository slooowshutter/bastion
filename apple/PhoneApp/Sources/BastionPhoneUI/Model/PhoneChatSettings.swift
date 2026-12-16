import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias W = PhoneTheme.Workspaces

/// The model that "+" starts a chat with, saved on this phone. Drawn as the
/// "New workspace" sheet: a head, a short line, then one group per agent.
/// Saving never changes a chat that exists.
struct PhoneChatSettings: View {
    var choices: [NewChatModel]
    @Binding var selected: NewChatModel?
    var save: (NewChatModel) -> Void
    var done: () -> Void
    var effort: String = ""
    var efforts: (NewChatModel) -> [AgentChoice] = { _ in [] }
    var saveEffort: (String, NewChatModel) -> Void = { _, _ in }

    var body: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Choose a model and effort for new chats. Existing chats keep their settings.")
                        .phoneFont(W.detailSize, lineHeight: N.lineHeight)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .accessibilityIdentifier("defaultModel.intro")
                    ForEach(Array(NewChatModel.byAgent(choices).enumerated()), id: \.offset) { place, group in
                        Text(group.first?.agentName ?? "")
                            .phoneFont(W.groupSize, .medium)
                            .foregroundStyle(C.mute)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.top, place == 0 ? W.groupTopFirst + N.introBottom : W.groupTop)
                            .padding(.bottom, W.groupBottom)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group) { model in
                            row(model)
                            if model.sameModel(as: selected) { effortMenu(model) }
                        }
                    }
                }
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.defaultModel")
    }

    private var head: some View {
        HStack(spacing: 0) {
            Text("Default model")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Done", action: done)
                .phoneFont(N.cancelSize, .medium)
                .foregroundStyle(C.text)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("defaultModel.done")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }

    private func row(_ choice: NewChatModel) -> some View {
        let on = choice.sameModel(as: selected)
        return Button {
            save(choice)
            selected = choice
        } label: {
            HStack(spacing: N.rowGap) {
                Text(choice.name)
                    .phoneFont(W.nameSize)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: N.gap)
                if on {
                    Image(systemName: "checkmark")
                        .phoneFont(N.icon, .semibold)
                        .foregroundStyle(C.text)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, W.rowVertical)
            .frame(maxWidth: .infinity, minHeight: N.rowHeight, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side - W.washInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(NewWorkspaceRowStyle())
        .accessibilityLabel("\(choice.name), \(choice.agentName)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("settings.defaultModel.\(choice.id)")
    }

    private func effortMenu(_ model: NewChatModel) -> some View {
        let options = efforts(model)
        let selected = options.first { $0.id.utf8.elementsEqual(effort.utf8) }?.id ?? ""
        let value = selected.isEmpty ? "Agent default" : ModelChoices.effortName(selected)
        return Menu {
            ForEach(options) { option in
                Button {
                    saveEffort(option.id, model)
                } label: {
                    let title = option.id.isEmpty ? "Agent default" : option.name
                    if option.id == selected {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(verbatim: title)
                    }
                }
                .accessibilityIdentifier("settings.defaultEffort.\(option.id.isEmpty ? "default" : option.id)")
            }
        } label: {
            HStack(spacing: N.rowGap) {
                Text("Effort").foregroundStyle(C.mute)
                Spacer(minLength: N.gap)
                Text(verbatim: value).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
            }
            .phoneFont(W.detailSize)
            .foregroundStyle(C.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, W.rowVertical)
            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Effort for \(model.name)")
        .accessibilityValue(Text(verbatim: value))
        .accessibilityIdentifier("settings.defaultEffort")
    }
}
