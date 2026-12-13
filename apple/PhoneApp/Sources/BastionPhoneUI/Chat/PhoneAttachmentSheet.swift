import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet

enum PhoneAttachmentAction {
    case camera, photos, files, terminal, changes

    func available(on route: PhoneAttachmentTarget.Route, thread: Bool, changes: PhoneGitKey?) -> Bool {
        switch self {
        case .camera, .files, .photos: true
        case .terminal: !thread
        case .changes: !thread && changes == PhoneGitKey(recordID: route.recordID, workspaceID: route.workspaceID)
        }
    }
}

struct PhoneAttachmentSheet: View {
    let terminal: Bool
    let changes: Bool
    let pick: (PhoneAttachmentAction) -> Void
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: S.gap) {
                HStack {
                    Text("Add to chat").phoneFont(S.sheetTitleSize, .semibold)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .phoneFont(S.actionSize, .medium)
                        .foregroundStyle(C.accent)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                }
                let tiles = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: S.gap)) : AnyLayout(HStackLayout(spacing: S.gap))
                tiles {
                    #if os(iOS)
                    tile("Camera", "camera", .camera)
                    #endif
                    tile("Photos", "photo", .photos)
                    tile("Files", "folder", .files)
                }
                if terminal || changes {
                    VStack(spacing: 0) {
                        if terminal { row("Terminal", "apple.terminal", .terminal) }
                        if terminal && changes { Divider() }
                        if changes { row("Changes", "doc.text.magnifyingglass", .changes) }
                    }
                    .background(C.raised, in: RoundedRectangle(cornerRadius: S.actionRadius))
                }
            }
            .padding(PhoneTheme.Metric.side)
        }
        .buttonStyle(PhonePlainStyle())
        .foregroundStyle(C.text)
        .presentationBackground(C.bg)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("composer.attachmentSheet")
    }

    private func tile(_ title: String, _ symbol: String, _ action: PhoneAttachmentAction) -> some View {
        Button { pick(action) } label: {
            VStack(spacing: S.gap) {
                Image(systemName: symbol).phoneFont(S.sheetTitleSize).accessibilityHidden(true)
                Text(title).phoneFont(S.actionSize, .medium)
            }
            .padding(.vertical, PhoneTheme.Metric.side)
            .frame(maxWidth: .infinity)
            .background(C.raised, in: RoundedRectangle(cornerRadius: S.actionRadius))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private func row(_ title: String, _ symbol: String, _ action: PhoneAttachmentAction) -> some View {
        Button { pick(action) } label: {
            HStack(spacing: S.gap) {
                Image(systemName: symbol).foregroundStyle(C.soft)
                Text(title)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(C.faint)
            }
            .phoneFont(S.rowSize)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .frame(minHeight: S.rowHeight)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}
