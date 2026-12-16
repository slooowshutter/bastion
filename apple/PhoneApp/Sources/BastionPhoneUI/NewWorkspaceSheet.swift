import SwiftUI

// "New workspace" of the list (owner, 21 Nov 2026): the projects of the
// connected Macs. A tap makes a workspace in that project, on that Mac; the
// host names it, makes its branch and folder, and runs its setup.

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias W = PhoneTheme.Workspaces

struct NewWorkspaceSheet: View {
    var projects: [PhoneProject]
    /// The names of the hosts that show a row of 5.3 (not connected): said when no project shows.
    var hostsAway: [String]
    /// The names of every paired host.
    var hosts: [String]
    /// `create_workspace`, then the new workspace opens; throws a `PhoneCreateError`.
    var make: @MainActor @Sendable (PhoneProject) async throws -> Void
    var model: PhoneModel?
    var open: (@MainActor (PhoneGitKey, String?) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var start: PhoneWorkspaceStart?
    @State private var detent = PresentationDetent.medium
    /// The project whose workspace is on its way.
    @State private var making: PhoneProject.ID?
    @State private var failure: String?
    @State private var offered: [PhoneProject] = []

    /// The machine names show when the projects come from more than one Mac.
    private var manyMachines: Bool { Set(projects.map(\.recordID)).count > 1 }

    var body: some View {
        Group {
            if let start, let open {
                NewWorkspaceMessage(start: start, open: open)
            } else {
                choices
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .interactiveDismissDisabled(making != nil || start?.busy == true || start?.draft.isEmpty == false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.newWorkspace")
    }

    private var choices: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let model, open != nil, !projects.isEmpty {
                        Button {
                            guard making == nil else { return }
                            detent = .large
                            start = PhoneWorkspaceStart(model: model)
                        } label: {
                            Label("Start with a message", systemImage: "square.and.pencil")
                                .phoneFont(N.footSize, .medium)
                                .foregroundStyle(C.accent)
                                .frame(minHeight: PhoneTheme.Metric.tap)
                        }
                        .buttonStyle(PhonePlainStyle())
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .disabled(making != nil)
                        .accessibilityIdentifier("newWorkspace.withMessage")
                    }
                    Text(projects.isEmpty ? emptyText : "Pick a project. \(maker) makes a new branch and folder for it, then a chat starts.")
                        .phoneFont(W.detailSize, lineHeight: N.lineHeight)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.bottom, N.introBottom)
                        .accessibilityIdentifier("newWorkspace.intro")
                    ForEach(projects) { row($0) }
                    if let failure {
                        Text("No workspace was made: \(failure).")
                            .phoneFont(W.detailSize, lineHeight: N.lineHeight)
                            .foregroundStyle(C.del)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.top, N.failureTop)
                            .accessibilityIdentifier("newWorkspace.error")
                    }
                }
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
        }
        .onChange(of: projects, initial: true) { _, next in offered = next }
        .onDisappear { offered = [] }
    }

    /// The host that makes the workspace: its name when every project is of one host.
    private var maker: String {
        let names = Set(projects.map(\.machine.name))
        guard names.count == 1, let name = names.first, !name.isEmpty else { return "Its machine" }
        return name
    }

    private var emptyText: String {
        if !hostsAway.isEmpty {
            let one = hostsAway.count == 1
            return "\(Self.names(hostsAway)) \(one ? "is" : "are") not connected right now. Projects show here once \(one ? "it is" : "one is")."
        }
        return "No project to start from yet. Add a project on \(Self.names(hosts)), then come back."
    }

    /// "charlot", "charlot and Home Mac", "A, B and C"; "your Mac" with no name.
    static func names(_ names: [String]) -> String {
        let named = names.filter { !$0.isEmpty }
        guard let last = named.last else { return ChatScreen.hostName("") }
        return named.count == 1 ? last : named.dropLast().joined(separator: ", ") + " and " + last
    }

    private var head: some View {
        HStack(spacing: 0) {
            Text("New workspace")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Cancel") { dismiss() }
                .phoneFont(N.cancelSize)
                .foregroundStyle(making == nil ? C.soft : C.faint)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .disabled(making != nil)
                .accessibilityIdentifier("newWorkspace.cancel")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }

    private func collisionLabel(_ project: PhoneProject, in choices: [PhoneProject]) -> String? {
        guard choices.contains(where: { $0.name == project.name && $0.id != project.id }) else { return nil }
        return project.workspaceLabel(in: choices, model: model)
    }

    private func row(_ project: PhoneProject) -> some View {
        let label = collisionLabel(project, in: projects)
        let target = model.flatMap { PhoneWorkspaceProject(project, model: $0) }
        return Button { pick(project, label: label, target: target) } label: {
            HStack(spacing: N.rowGap) {
                Image(systemName: "folder")
                    .phoneFont(N.icon)
                    .foregroundStyle(C.soft)
                    .frame(width: N.iconWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: W.rowLineGap) {
                    Text(verbatim: label ?? project.name)
                        .phoneFont(W.nameSize)
                        .foregroundStyle(C.text)
                        .lineLimit(label == nil ? 1 : nil)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: label != nil)
                        .multilineTextAlignment(.leading)
                    if label == nil, manyMachines {
                        PhoneMachineName(machine: project.machine, size: W.machineSize, dot: W.machineDot, gap: W.machineGap, color: project.machine.color)
                    }
                }
                Spacer(minLength: N.gap)
                if making == project.id {
                    ProgressView().controlSize(.small).tint(C.soft)
                } else {
                    Image(systemName: "chevron.right")
                        .phoneFont(N.chevron, .semibold)
                        .foregroundStyle(C.faint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, W.rowVertical)
            .frame(maxWidth: .infinity, minHeight: N.rowHeight, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side - W.washInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(NewWorkspaceRowStyle())
        .disabled(making != nil || (model != nil && target == nil))
        .opacity(making != nil && making != project.id ? PhoneTheme.Metric.pressed : 1)
        .accessibilityLabel(label ?? (manyMachines ? "\(project.name), on \(project.machine.name)" : project.name))
        .accessibilityHint("Makes a new workspace in this project")
        .accessibilityIdentifier("newWorkspace.project.\(project.projectID)")
        .id(label ?? project.name)
    }

    private func pick(_ project: PhoneProject, label: String?, target: PhoneWorkspaceProject?) {
        func current() -> Bool {
            guard offered == projects, offered.count(where: { $0.id == project.id }) == 1, start == nil else { return false }
            guard let model else { return true }
            // A sibling can change the number shown for an otherwise unchanged project.
            return target?.current(model) != nil && collisionLabel(project, in: PhoneRoot.projects(of: model.hosts)) == label
        }
        guard making == nil, current() else { return }
        making = project.id
        failure = nil
        Task {
            guard current() else { making = nil; return }
            do {
                try await make(project)
                making = nil
                dismiss()
            } catch {
                failure = PhoneCreateError.of(error).message
                making = nil
            }
        }
    }
}

/// The wash under the finger, as the rows of the list. Also the rows of `PhoneChatSettings`.
struct NewWorkspaceRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: W.washRadius, style: .continuous)
                    .fill(configuration.isPressed ? C.hover : .clear)
            )
            .padding(.horizontal, W.washInset)
    }
}
