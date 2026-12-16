import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias M = PhoneTheme.Metric
private typealias N = PhoneTheme.NewWorkspace
private typealias S = PhoneTheme.Start

struct NewWorkspaceMessage: View {
    @Bindable var start: PhoneWorkspaceStart
    let open: @MainActor (PhoneGitKey, String?) -> Void

    var fromHome = false
    @State private var opened = false
    @State private var reviewing = false
    private var composing: Bool { fromHome && !reviewing && start.phase == .editing }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @FocusState private var writing: Bool

    var body: some View {
        let selection = start.target
        VStack(spacing: 0) {
            HStack(spacing: N.gap) {
                if reviewing && start.phase == .editing {
                    headerAction("Back") {
                        writing = false
                        reviewing = false
                    }
                    .foregroundStyle(C.soft)
                    .accessibilityIdentifier("home.start.back")
                } else {
                    headerAction(start.busy ? "Stop waiting" : "Close") {
                        if start.busy { start.stop() } else { dismiss() }
                    }
                    .foregroundStyle(C.soft)
                    .accessibilityIdentifier("newWorkspace.close")
                }
                Spacer(minLength: 0)
                if composing {
                    headerAction("Review") {
                        guard scene == .active, selection == start.target, start.canReview else { return }
                        writing = false
                        reviewing = true
                    }
                    .foregroundStyle(start.canReview ? C.accent : C.faint)
                    .disabled(scene != .active || !start.canReview)
                    .accessibilityIdentifier("home.start.review")
                } else if start.phase == .editing {
                    headerAction("Create") {
                        writing = false
                        guard scene == .active, selection == start.target else { return }
                        start.create()
                    }
                    .foregroundStyle(start.canCreate ? C.accent : C.faint)
                    .disabled(scene != .active || !start.canCreate)
                    .accessibilityIdentifier("newWorkspace.create")
                }
            }
            .phoneFont(N.cancelSize, .medium)
            .buttonStyle(PhonePlainStyle())
            .frame(minHeight: N.headHeight)
            .padding(.horizontal, M.side)
            .padding(.top, N.headTop)

            ScrollView {
                VStack(alignment: .leading, spacing: N.gap) {
                    Text(composing ? "What should we build?" : fromHome ? "Review workspace" : "What are you building?")
                        .phoneFont(N.titleSize, .semibold)
                        .accessibilityAddTraits(.isHeader)
                    if start.phase == .editing {
                        projectMenu
                        if composing {
                            if let problem = start.draftProblem { detail(problem, color: C.del) }
                        } else {
                            if start.target != nil && !start.hidesTarget {
                                modelMenu
                                if let notice = start.modelNotice { detail(notice) }
                            }
                            if let problem = start.validation { detail(problem, color: C.del) }
                            detail("Create makes a new branch on the selected Mac. Keep this sheet open. When setup finishes, the first chat starts and your message is sent once.")
                        }
                    } else {
                        progress
                    }
                    Text("First message").phoneFont(S.lineSize, .medium)
                    if start.phase == .editing {
                        let target = start.target
                        TextField("Tell the agent what to do", text: Binding(
                            get: { start.draft },
                            set: { if start.target == target && start.phase == .editing { start.draft = $0 } }
                        ), axis: .vertical)
                            .focused($writing)
                            .textFieldStyle(.plain)
                            .phoneFont(N.cancelSize)
                            .frame(minHeight: M.tap, alignment: .topLeading)
                            .padding(N.gap)
                            .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.sunk))
                            .disabled(start.target == nil || start.hidesTarget)
                            .accessibilityLabel("First message")
                            .accessibilityIdentifier("newWorkspace.prompt")
                            .id(target?.id)
                    } else {
                        Text(verbatim: start.draft)
                            .phoneFont(S.lineSize)
                            .textSelection(.enabled)
                    }
                }
                .foregroundStyle(C.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, M.side)
                .padding(.bottom, M.side)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            guard !opened else { return }
            opened = true
            start.applyInitialMachine()
            guard !fromHome && start.target == nil else { return }
            let projects = start.projects
            if projects.count == 1, let project = projects.first { start.select(project) }
        }
        .task(id: start.target) {
            if start.loading { await start.loadModels() }
        }
        .onChange(of: start.phase) {
            if start.phase == .sent { showWorkspace() }
        }
        .onChange(of: scene) {
            if scene != .active { start.stop() }
        }
        .onDisappear {
            start.filterProjects(on: nil)
            start.stop()
        }
    }

    private func headerAction(_ title: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .frame(minWidth: M.tap, minHeight: M.tap)
                .contentShape(Rectangle())
        }
    }

    private func showWorkspace() {
        guard scene == .active, let destination = start.destination else { return }
        open(destination, start.chat?.chatID)
        dismiss()
    }

    @ViewBuilder private var projectMenu: some View {
        let projects = start.projects
        let macs = start.machines(in: projects)
        let filter = start.filter
        let selected = start.target
        let visible = start.visibleProjects(in: projects)
        if macs.count > 1 {
            Menu {
                Button("All Macs") {
                    guard scene == .active, filter == start.filter else { return }
                    writing = false
                    start.filterProjects(on: nil)
                }
                ForEach(macs) { mac in
                    Button {
                        guard scene == .active, filter == start.filter else { return }
                        writing = false
                        start.filterProjects(on: mac)
                    } label: {
                        Text(verbatim: mac.label)
                    }
                }
            } label: {
                HStack(spacing: N.footGap) {
                    Text("Runs on").foregroundStyle(C.soft)
                    Spacer(minLength: 0)
                    Text(verbatim: filter?.label ?? "All Macs")
                    Image(systemName: "chevron.down")
                }
                .phoneFont(S.buttonSize, .medium)
                .frame(minHeight: M.tap)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(PhonePlainStyle())
            .accessibilityHint("Filter project choices without changing your selection.")
            .accessibilityIdentifier("newWorkspace.runsOn")
        }
        Menu {
            ForEach(visible) { project in
                let title = start.projectTitle(project, in: projects)
                Button {
                    guard scene == .active, selected == start.target else { return }
                    writing = false
                    start.choose(project, titled: title, on: filter)
                    if start.target != selected { reviewing = false }
                } label: {
                    Text(verbatim: title)
                }
            }
        } label: {
            HStack(spacing: N.footGap) {
                if let target = selected, projects.contains(target) {
                    PhoneProjectBadge(face: target.choice.face, size: N.iconWidth)
                    PhoneDot(color: target.choice.machine.color, size: M.hostDot)
                    Text(verbatim: start.projectLabel(target, in: projects))
                } else if let filter {
                    Text(verbatim: "Choose a project on \(filter.label)")
                } else {
                    Text(projects.isEmpty ? "No connected projects" : "Choose a project and Mac")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
            }
            .phoneFont(S.buttonSize, .medium)
            .frame(minHeight: M.tap)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .disabled(visible.isEmpty)
        .accessibilityIdentifier("newWorkspace.target")
        .onChange(of: macs) {
            if let filter, macs.count <= 1 || !macs.contains(filter) {
                start.filterProjects(on: nil)
            }
        }
    }

    private var modelMenu: some View {
        let target = start.target
        return Menu {
            ForEach(start.models) { model in
                Button {
                    guard scene == .active, start.phase == .editing, start.target == target,
                          !start.hidesTarget, start.models.contains(model) else { return }
                    start.choice = model
                } label: {
                    Text(verbatim: "\(model.agentName) · \(model.name)")
                }
            }
        } label: {
            HStack(spacing: N.footGap) {
                if start.loading {
                    ProgressView().controlSize(.small)
                    Text("Loading models…")
                } else if let model = start.choice {
                    Text(verbatim: "\(model.agentName) · \(model.name)")
                } else {
                    Text("Mac default")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
            }
            .phoneFont(S.buttonSize, .medium)
            .frame(minHeight: M.tap)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .disabled(start.loading || start.models.isEmpty)
        .accessibilityIdentifier("newWorkspace.model")
    }

    @ViewBuilder private var progress: some View {
        if let target = start.target { detail(start.projectLabel(target, in: start.projects)) }
        if let space = start.workspace, !space.name.isEmpty {
            Text(verbatim: space.label).phoneFont(N.titleSize, .medium)
            if !space.branch.isEmpty { detail(space.branch) }
        }
        if let problem = start.failure {
            detail(problem, color: C.del).accessibilityIdentifier("newWorkspace.failure")
            detail("You can select and copy your message below before leaving.")
        } else {
            HStack(spacing: N.footGap) {
                if start.busy { ProgressView().controlSize(.small) }
                switch start.phase {
                case .creating: detail("Creating workspace…")
                case .settingUp: detail(start.workspace.map { WorkspaceList.stepText($0.step) } ?? "Setting up")
                case .creatingChat, .waitingForChat: detail("Starting the first chat…")
                case .sending: detail("Sending your message…")
                case .sent: detail("Message sent.")
                case .stopped, .editing: EmptyView()
                }
            }
            .accessibilityIdentifier("newWorkspace.progress")
        }
        if !start.busy && start.destination != nil {
            Button("Open workspace", action: showWorkspace)
                .foregroundStyle(C.accent)
                .frame(minHeight: M.tap)
                .accessibilityIdentifier("newWorkspace.open")
        }
    }

    private func detail(_ text: String, color: Color = C.soft) -> some View {
        Text(verbatim: text)
            .phoneFont(S.lineSize, lineHeight: S.lineHeight)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
