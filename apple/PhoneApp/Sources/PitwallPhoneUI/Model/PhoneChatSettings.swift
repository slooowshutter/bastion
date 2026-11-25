import PitwallKit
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

    var body: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("New chats start with this model. Chats you already have keep theirs.")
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
                        ForEach(group) { row($0) }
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
        .preferredColorScheme(.dark)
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
        let on = selected?.id == choice.id
        return Button {
            save(choice)
            selected = choice
        } label: {
            HStack(spacing: N.rowGap) {
                Text(choice.name)
                    .phoneFont(W.nameSize)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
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
}
