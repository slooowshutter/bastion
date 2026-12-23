import BastionKit
import os
import SwiftUI

// The Ship sheet: a workspace's pull request on the phone (CONTRACTS-6.md 5.2 to 5.7), grounded in GitHub iOS,
// Claude iOS, and Linear iOS Mobbin references: compact header with circular close + GitHub link, full PR title hero
// with state & branch pills, single collapsible Status group (passing checks collapsed, failing/running expanded),
// Markdown description, vertical-rail Activity timeline, and a pinned Merge bar paired with a Merge Options sheet.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Ship

extension PhoneTheme {
    enum Ship {
        static let side: CGFloat = 16
        static let headHeight: CGFloat = 52
        static let headButton: CGFloat = 32
        static let titleSize: CGFloat = 16
        static let heroSize: CGFloat = 21
        static let eyebrowSize: CGFloat = 13.5
        static let branchSize: CGFloat = 12
        static let chipSize: CGFloat = 12.5
        static let chipHeight: CGFloat = 24
        static let cardRadius: CGFloat = 14
        static let rowHeight: CGFloat = 46
        static let rowSize: CGFloat = 15
        static let detailSize: CGFloat = 13.5
        static let captionSize: CGFloat = 12.5
        static let sectionSize: CGFloat = 13
        static let sectionTop: CGFloat = 22
        static let gap: CGFloat = 12
        static let icon: CGFloat = 16
        static let buttonHeight: CGFloat = 50
        static let buttonRadius: CGFloat = 14
        static let buttonSize: CGFloat = 16
        static let smallButtonHeight: CGFloat = 30
        static let avatar: CGFloat = 24
        static let radius: CGFloat = 28
        /// Sequoia pine: a calm earthy forest green that sits naturally beside warm stone and terracotta.
        static let pine = PhoneTheme.pair(0x3B7A57, 0x6FA883)
    }
}

struct PhoneShipSheet: View {
    var values: PhoneShipValues
    var actions: PhoneShipActions
    /// The pictures: what `read_pull_request` gave, drawn with no ask, at `now`.
    var details: BNPullRequestDetails?
    var now: Date?
    var archive: (@MainActor (BNPullRequest) -> PhoneArchiveTarget?)?

    @Environment(\.phoneShipRoute) private var shipRoute
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var reviewSource: PhoneReviewSource?
    @Environment(\.phoneReviewRoute) private var reviewRoute
    @State private var reviewSend = PhoneReviewSend()
    @State private var reviewChoice: PhoneReviewChoice?
    @State private var reviewTask: Task<Void, Never>?
    private let changes: PhoneChangesEntry?
    @State private var shownChanges: PhoneChangesEntry?

    @State private var read: BNPullRequestDetails?
    @State private var readOn: PhoneMachineLink.ID?
    @State private var choosingChat: PhoneShipChat?
    @State private var visible = false
    @State private var reading = false
    @State private var readFailure: String?
    @State private var checksExpanded: Bool?
    @State private var method: BNMergeMethod = .squash
    @State private var showingMethods = false
    @State private var confirmingMerge = false
    @State private var merge = PhoneShipMerge()
    @State private var pushing = false
    @State private var pushFailure: String?
    @State private var writeVisit = UUID()
    @State private var formTarget: PhoneShipWriteTarget?
    @State private var formVisit = UUID()
    @State private var refusal: PhoneShipWriteTarget?
    @State private var confirmation: UUID?
    @State private var confirmingForce = false
    /// The form of a new PR shows, with its draft. Not an optional draft: the form's task still reads it after a
    /// Create closed it.
    @State private var formOpen: Bool
    @State private var draft: PhoneShipDraft

    /// `formOpen`: the pictures, with the form of a new PR open.
    init(
        values: PhoneShipValues, actions: PhoneShipActions = PhoneShipActions(), details: BNPullRequestDetails? = nil,
        now: Date? = nil, formOpen: Bool = false, archive: (@MainActor (BNPullRequest) -> PhoneArchiveTarget?)? = nil,
        reviewSource: PhoneReviewSource? = nil, changes: PhoneChangesEntry? = nil
    ) {
        self.values = values
        self.actions = actions
        self.details = details
        self.now = now
        self.archive = archive
        self.reviewSource = reviewSource
        self.changes = changes
        _formOpen = State(initialValue: formOpen)
        _draft = State(initialValue: PhoneShipSheet.draft(values))
    }

    static func draft(_ values: PhoneShipValues) -> PhoneShipDraft {
        PhoneShipDraft(title: PhoneShip.defaultTitle(values.chatTitles, workspace: values.workspace.name), body: PhoneShip.defaultBody(values.chatTitles))
    }

    private var shown: BNPullRequestDetails? { read ?? details }
    private var pullRequest: BNPullRequest? { PhoneShip.pullRequest(git: values.git, details: shown) }
    private var step: PhoneShip.Step { PhoneShip.step(pullRequest, git: values.git, base: values.base) }
    private var git: BNGitState? { values.git }
    private var busy: Bool { merge.busy || pushing || reviewSend.busy }

    private var planReview: PhoneShipPlanReview? {
        guard let source = reviewSource else { return nil }
        return PhoneShipPlanReview(source, values: values, details: shown, readOn: readOn,
                                   visible: canLeave && choosingChat == nil && reviewRoute?.showing(source.key) == true)
    }

    private var writeTarget: PhoneShipWriteTarget? {
        guard visible, scenePhase == .active, let source = reviewSource, reviewRoute?.showing(source.key) == true else { return nil }
        return PhoneShipWriteTarget(source, values: values)
    }

    private var mergeOffer: PhoneShipMergeOffer? {
        guard visible, scenePhase == .active, !reading, !pushing, !reviewSend.busy, readFailure == nil,
              !formOpen, shownChanges == nil, !showingMethods, !confirmingForce, reviewChoice == nil, choosingChat == nil,
              let source = reviewSource, reviewRoute?.showing(source.key) == true else { return nil }
        return PhoneShipMergeOffer(source, values: values, details: shown, readOn: readOn, method: method)
    }

    /// Passing checks start collapsed; failed or running checks start expanded inline (GitHub iOS).
    private func isChecksOpen(_ pullRequest: BNPullRequest) -> Bool {
        checksExpanded ?? PhoneShip.checksOpenByDefault(pullRequest)
    }

    var body: some View {
        let offer = mergeOffer
        let reviewed = formTarget
        let opened = formVisit
        let visit = writeVisit
        let selected = confirmation
        VStack(spacing: 0) {
            if formOpen {
                PhoneShipForm(
                    draft: $draft, values: values,
                    stale: reviewSource != nil && (reviewed == nil || reviewed != writeTarget),
                    back: {
                        formOpen = false
                        formTarget = nil
                        formVisit = UUID()
                    },
                    create: { submitted in
                        guard let reviewed, let source = reviewSource else { throw PhoneShipWriteTarget.changed }
                        let request = submitted.request(for: reviewed.workspace.id.workspaceID)
                        try await reviewed.send(.createPullRequest(request), on: source) {
                            opened == formVisit && visit == writeVisit && formOpen && formTarget == reviewed && writeTarget == reviewed && !busy
                        }
                        guard visible, formOpen, opened == formVisit,
                              let current = writeTarget, reviewed.sameBranch(as: current) else { return }
                        formTarget = nil
                        formOpen = false
                        await reload()
                    })
            } else {
                head
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .padding(.horizontal, S.side)
                        .padding(.top, 8)
                        .padding(.bottom, S.sectionTop + 8)
                }
                .scrollIndicators(.hidden)
                .refreshable { await reload() }
                foot(offer)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(S.radius)
        .presentationBackground(C.bg)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.ship")
        .task(id: values.workspace.id) { if details == nil { await reload() } }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            formVisit = UUID()
            retireWrites()
            merge.dismiss()
            choosingChat = nil
            reviewTask?.cancel()
        }
        // 5.7.3: the app comes to the front, GitHub is asked now.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                formVisit = UUID()
                retireWrites(keepDraftTarget: phase == .inactive)
                merge.dismiss()
                choosingChat = nil
                reviewChoice = nil
                reviewTask?.cancel()
            }
            if phase == .active, details == nil { Task { await reload() } }
        }
        // A sheet opened while the host was away reads once it is back.
        .onChange(of: values.connected) { _, connected in
            if connected, details == nil { Task { await reload() } }
        }
        .sheet(item: $shownChanges) { entry in
            PhoneChangesSheet(entry: entry, title: "Workspace changes")
        }
        .sheet(isPresented: $showingMethods) {
            PhoneShipMethodsSheet(selected: method, base: values.base) { picked in
                method = picked
                showingMethods = false
            }
        }
        .onChange(of: writeTarget) { _, current in
            // A brief interruption retires captured taps. Only the exact same draft can resume.
            retireWrites(keepDraftTarget: scenePhase == .inactive || current == formTarget)
        }
        .onChange(of: confirmingForce) { _, open in
            if !open { confirmation = nil }
        }
        .onChange(of: offer) { _, _ in
            if !merge.attempted { merge.dismiss() }
        }
        .onChange(of: merge.review?.id) { _, id in confirmingMerge = id != nil }
        .onChange(of: confirmingMerge) { _, open in
            if !open, merge.review != nil { merge.dismiss() }
        }
        .confirmationDialog(
            merge.review?.question ?? "", isPresented: $confirmingMerge, titleVisibility: .visible, presenting: merge.review
        ) { selected in
            Button(PhoneShip.mergeLabel(selected.offer.method)) {
                guard let source = reviewSource else { return }
                merge.confirm(selected, source: source, current: { mergeOffer }, visible: {
                    visible && scenePhase == .active && reviewRoute?.showing(source.key) == true
                }, refresh: { await reload() })
            }
            .accessibilityIdentifier("ship.merge.confirm")
            Button("Cancel", role: .cancel) { merge.dismiss() }
        } message: { selected in
            Text(verbatim: selected.message)
        }
        .confirmationDialog("Push with force?", isPresented: $confirmingForce, titleVisibility: .visible) {
            Button("Push with force", role: .destructive) {
                guard let selected, selected == confirmation, let refusal, refusal == writeTarget else { return }
                confirmation = nil
                push(refusal, visit: visit, force: true)
            }
                .accessibilityIdentifier("ship.push.force.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            if let refusal {
                Text(verbatim: "\(refusal.repository) · \(refusal.workspace.branch)\n\nThe commits of origin that this branch does not have are replaced. Only a commit this branch saw is replaced.")
            }
        }
    }

    // MARK: The head (Claude iOS circular close, centered title, trailing GitHub action)

    private var head: some View {
        let url = pullRequest?.url ?? ""
        let showsGitHub = values.gitHub && url.hasPrefix("https://")
        return ZStack {
            HStack(spacing: 6) {
                Text(pullRequest.map { "Pull request #\($0.number)" } ?? "Pull request")
                    .phoneFont(S.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("ship.title")
                if reading {
                    ProgressView().controlSize(.mini).tint(C.soft).accessibilityLabel("Reading the pull request")
                }
            }
            .padding(.horizontal, 52)
            HStack {
                circleButton("xmark", label: "Close", id: "ship.close", color: C.soft) { merge.dismiss(); dismiss() }
                Spacer(minLength: 0)
                if showsGitHub {
                    circleButton("arrow.up.right", label: "Open on GitHub", id: "ship.github", color: C.text) { open(url) }
                }
            }
        }
        .padding(.horizontal, S.side - 6)
        .padding(.top, 8)
        .frame(minHeight: S.headHeight)
    }

    private func circleButton(_ icon: String, label: String, id: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .phoneFont(13, .bold)
                .foregroundStyle(color)
                .frame(width: S.headButton, height: S.headButton)
                .background(Circle().fill(C.hover))
                .tapTarget(width: S.headButton, height: S.headButton)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: The content (GitHub iOS PR detail order: Identity → Status → Description → Activity)

    @ViewBuilder private var content: some View {
        hero
        if !values.gitHub {
            note("Pull requests need a GitHub origin for this project, and a GitHub login for its organization. Add them on your Mac, in the project's settings.")
                .accessibilityIdentifier("ship.noGitHub")
        } else {
            let chat = reading || busy || readFailure != nil ? nil : reviewSource?.shipChat(values, details: shown, readOn: readOn)
            let track = reading || busy || readFailure != nil ? nil : PhoneShipTrack(values, details: shown, method: method)
            if let track { PhoneShipTrackView(track: track) }
            if step == .merged, let pullRequest { mergedBanner(pullRequest) }
            statusCard(changes: track?.changes, number: chat?.number)
            if let track, step != .merged { stageCard(track) }
            if let planReview {
                PhoneShipPlanReviewCard(review: planReview, current: { self.planReview })
            }
            if let chat, !chat.chats.isEmpty, let source = reviewSource, let route = reviewRoute,
               route.showing(source.key) {
                openChat(chat, source: source, route: route)
            }
            if !values.connected {
                note("Waiting for \(PhoneCreateError.hostName(values.workspace.machine.name)) to connect.")
                    .accessibilityIdentifier("ship.offline")
            }
            if let ended = values.gitEnded { failureLine(ended, id: "ship.gitEnded") }
            if readFailure == nil, let prError = git?.prError, !prError.isEmpty { failureLine(prError, id: "ship.prError") }
            if let pushFailure { failureLine(pushFailure, id: "ship.push.error") }
            if let message = merge.message { failureLine(message, id: "ship.merge.error") }
            words
        }
    }

    private func stageCard(_ track: PhoneShipTrack) -> some View {
        let color = PhoneStageChip.color(track.stage)
        return HStack(alignment: .top, spacing: S.gap) {
            Image(systemName: PhoneStageChip.symbol(track.stage))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: S.gap / 2) {
                Text(track.title)
                    .phoneFont(S.rowSize, .semibold)
                    .foregroundStyle(C.text)
                    .accessibilityIdentifier("ship.stage")
                if let next = track.next {
                    Text(next)
                        .phoneFont(S.detailSize, lineHeight: 18)
                        .foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ship.next")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(S.gap)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: S.cardRadius))
        .padding(.top, S.gap)
    }

    private var canLeave: Bool {
        visible && scenePhase == .active && !busy && !reading && readFailure == nil && !formOpen
            && shownChanges == nil && !showingMethods && !confirmingMerge && !confirmingForce && reviewChoice == nil
    }

    private func openChat(_ chat: PhoneShipChat, source: PhoneReviewSource, route: PhoneReviewRoute) -> some View {
        Button {
            guard canLeave, choosingChat == nil else { return }
            if chat.chats.count == 1, let only = chat.chats.first {
                chat.open(only, from: source, details: shown, readOn: readOn, route: route, active: canLeave)
            } else if route.showing(source.key), source.shipChat(details: shown, readOn: readOn) == chat {
                choosingChat = chat
            }
        } label: {
            Label("Open the chat", systemImage: "bubble.left")
                .phoneFont(S.rowSize, .semibold)
                .foregroundStyle(C.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!canLeave)
        .accessibilityIdentifier("ship.chat")
        .confirmationDialog("Open a chat", isPresented: Binding(
            get: { choosingChat != nil }, set: { if !$0 { choosingChat = nil } }),
            titleVisibility: .visible, presenting: choosingChat
        ) { selected in
            ForEach(selected.chats) { choice in
                Button {
                    selected.open(choice, from: source, details: shown, readOn: readOn, route: route, active: canLeave)
                } label: { Text(verbatim: choice.name) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Eyebrow (workspace and PR number), full PR title, state and branch direction.
    private var hero: some View {
        let prTitle = (shown?.title.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(values.workspace.name)
                    .phoneFont(S.eyebrowSize, .medium)
                    .foregroundStyle(C.soft)
                    .lineLimit(1)
                if let pullRequest {
                    Text("#\(pullRequest.number)")
                        .phoneFont(S.eyebrowSize)
                        .monospacedDigit()
                        .foregroundStyle(C.faint)
                }
                Spacer(minLength: 0)
            }
            Text(verbatim: prTitle ?? values.workspace.name)
                .phoneFont(S.heroSize, .bold)
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(prTitle != nil ? "ship.prTitle" : "ship.heroTitle")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    if let pullRequest { stateChip(pullRequest.state) }
                    branchPill
                }
                VStack(alignment: .leading, spacing: 6) {
                    if let pullRequest { stateChip(pullRequest.state) }
                    branchPill
                }
            }
        }
    }

    private var branchPill: some View {
        HStack(spacing: 4) {
            Text(values.workspace.branch).lineLimit(1).truncationMode(.middle)
            Text("→").foregroundStyle(C.faint)
            Text(values.base).lineLimit(1).fixedSize()
        }
        .phoneFont(S.branchSize, mono: true)
        .foregroundStyle(C.soft)
        .padding(.horizontal, 8)
        .frame(minHeight: S.chipHeight)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(C.sunk))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(C.line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(values.workspace.branch) into \(values.base)")
    }

    private func stateChip(_ state: BNPullRequestState) -> some View {
        let color: Color =
            switch state {
            case .open: S.pine
            case .merged: C.accent
            case .draft: C.soft
            default: C.mute
            }
        return HStack(spacing: 4) {
            Image(systemName: state == .merged ? "arrow.triangle.merge" : state == .closed ? "xmark.circle" : "arrow.triangle.pull")
                .font(.system(size: S.chipSize - 1, weight: .semibold))
            Text(PhoneShip.stateWord(state))
        }
        .phoneFont(S.chipSize, .semibold)
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .frame(minHeight: S.chipHeight)
        .background(Capsule().fill(color.opacity(0.14)))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ship.state")
    }

    @ViewBuilder private func mergedBanner(_ pullRequest: BNPullRequest) -> some View {
        HStack(spacing: S.gap) {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(C.accent))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Merged into \(values.base)")
                    .phoneFont(S.rowSize, .semibold)
                    .foregroundStyle(C.text)
                Text("The workspace stays until you archive it.")
                    .phoneFont(S.captionSize)
                    .foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ship.merged")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, S.gap + 2)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).fill(C.accentSoft))
        .overlay(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).stroke(C.accent.opacity(0.28)))
        .padding(.top, 16)
        if let shipRoute, let archive, values.connected, values.gitEnded == nil,
            !reading, !busy, readFailure == nil, shown?.pullRequest.state == .merged, shown?.pullRequest.number == pullRequest.number,
            let target = archive(pullRequest), target.id.workspaceID == values.workspace.id, target.projectID == values.projectID,
            target.branch == values.workspace.branch {
            Button("Archive workspace") {
                guard archive(pullRequest) == target else { return }
                shipRoute(.archive(target))
            }
            .buttonStyle(PhonePlainStyle())
            .phoneFont(S.rowSize, .semibold)
            .foregroundStyle(C.accent)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .accessibilityHint("Review what will be archived before confirming")
            .accessibilityIdentifier("ship.archive")
        }
    }

    // MARK: Status card (Reviews, collapsible Checks, branch state)

    @ViewBuilder private func statusCard(changes: PhoneShipTrack.Changes?, number: UInt32?) -> some View {
        let rows = statusItems(number: number)
        if changes != nil || !rows.isEmpty {
            VStack(spacing: 0) {
                if let changes { changesRow(changes) }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                    if changes != nil || index > 0 { hairline }
                    item
                }
            }
            .background(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).stroke(C.line))
            .padding(.top, S.side)
        }
    }

    private func changesRow(_ totals: PhoneShipTrack.Changes) -> some View {
        let available = changes?.id.workspaceID == values.workspace.id && changes?.source()?.key == changes?.id
        let counts = HStack(spacing: S.gap / 2) {
            Text("+\(PhoneFormat.count(totals.added))").foregroundStyle(S.pine)
            Text("−\(PhoneFormat.count(totals.removed))").foregroundStyle(C.del)
            if available {
                Image(systemName: "chevron.right").foregroundStyle(C.soft)
            }
        }
        .phoneFont(S.detailSize, .medium, mono: true)
        .monospacedDigit()
        return Button {
            guard !busy, !reading, !formOpen, shownChanges == nil, let changes,
                  changes.id.workspaceID == values.workspace.id, changes.source()?.key == changes.id else { return }
            shownChanges = changes
        } label: {
            ViewThatFits(in: .horizontal) {
                row(icon: "doc.badge.plus", iconColor: C.soft, title: "Changes") { counts }
                VStack(alignment: .leading, spacing: S.gap / 2) {
                    Text("Changes").phoneFont(S.rowSize, .medium).foregroundStyle(C.text)
                    counts
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(S.gap)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!available)
        .accessibilityLabel(Text(verbatim: totals.spoken))
        .accessibilityHint(available ? "Shows the files changed in this workspace" : "")
        .accessibilityIdentifier("ship.changes")
    }

    private func statusItems(number: UInt32?) -> [AnyView] {
        var items: [AnyView] = []
        if let pullRequest, PhoneShip.isOpen(pullRequest) || pullRequest.state == .closed {
            items.append(AnyView(checksGroup(pullRequest, number: number)))
            if let review = PhoneShip.reviewWord(pullRequest.reviewDecision) {
                let color: Color = pullRequest.reviewDecision == "APPROVED" ? S.pine : pullRequest.reviewDecision == "CHANGES_REQUESTED" ? C.del : C.amber
                let icon = pullRequest.reviewDecision == "APPROVED" ? "checkmark.seal.fill" : pullRequest.reviewDecision == "CHANGES_REQUESTED" ? "exclamationmark.bubble.fill" : "eye"
                items.append(
                    AnyView(
                        row(icon: icon, iconColor: color, title: "Review") {
                            Text(review).phoneFont(S.detailSize, .medium).foregroundStyle(color)
                        }
                        .accessibilityIdentifier("ship.review")))
            }
            if pullRequest.conflicts {
                items.append(
                    AnyView(
                        row(icon: "exclamationmark.triangle.fill", iconColor: C.del, title: "Conflicts") {
                            Text("with \(values.base)").phoneFont(S.detailSize, .medium).foregroundStyle(C.del)
                        }))
            }
        }
        if let git {
            if pullRequest == nil && step != .merged {
                items.append(
                    AnyView(
                        row(icon: "point.3.connected.trianglepath.dotted", iconColor: C.soft, title: "Commits") {
                            detail(git.ahead == 0 ? "None yet" : git.ahead == 1 ? "1 commit ahead" : "\(git.ahead) commits ahead")
                        }))
            }
            if git.uncommitted > 0 {
                items.append(
                    AnyView(
                        row(icon: "pencil.line", iconColor: C.amber, title: "Not committed") {
                            detail(git.uncommitted == 1 ? "1 file" : "\(git.uncommitted) files")
                        }
                        .accessibilityIdentifier("ship.uncommitted")))
            }
            if git.unpushed > 0 && step != .merged {
                items.append(
                    AnyView(
                        row(icon: "arrow.up.circle", iconColor: C.soft, title: "Not pushed") {
                            HStack(spacing: 8) {
                                detail(git.unpushed == 1 ? "1 commit" : "\(git.unpushed) commits")
                                let target = writeTarget
                                let visit = writeVisit
                                let canForce = target != nil && refusal == target
                                smallButton(pushing ? "Pushing…" : canForce ? "Push with force…" : "Push", id: "ship.push",
                                            off: busy || !values.connected || (reviewSource != nil && target == nil)) {
                                    guard let target, target == writeTarget, visit == writeVisit, !busy else { return }
                                    if canForce, refusal == target {
                                        confirmation = UUID()
                                        confirmingForce = true
                                    } else if !canForce, refusal == nil {
                                        push(target, visit: visit, force: false)
                                    }
                                }
                            }
                        }))
            }
            if git.behind > 0 && step != .merged {
                items.append(
                    AnyView(
                        row(icon: "arrow.down.circle", iconColor: C.soft, title: "Behind \(values.base)") {
                            detail(git.behind == 1 ? "1 commit" : "\(git.behind) commits")
                        }))
            }
        }
        return items
    }

    // Only the watched snapshot pairs checks with timings. The details
    // response can describe an older run of the same check.
    private func timedGit(for pull: BNPullRequest, number: UInt32?) -> BNGitState? {
        guard let git, git.hasPullRequest, !git.checkTimings.isEmpty, git.pullRequest == pull,
              !reading, !busy, readFailure == nil, PhoneShipTrack(values, details: shown) != nil
        else { return nil }
        // The live sheet gets its number only after verifying the Mac and read generation.
        if reviewSource != nil { return number == pull.number ? git : nil }
        if let shown {
            guard shown.hasPullRequest, shown.pullRequest.number == pull.number, shown.pullRequest.state == pull.state,
                  shown.pullRequest.url.utf8.elementsEqual(pull.url.utf8) else { return nil }
        }
        return git
    }

    @ViewBuilder private func checksGroup(_ pullRequest: BNPullRequest, number: UInt32?) -> some View {
        let open = isChecksOpen(pullRequest)
        let checks = PhoneShipTrack.Checks(pullRequest)
        let tone = PhoneShipCheckRow.look(for: checks.state)
        let title = number.map { "Checks #\($0)" } ?? "Checks"
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { checksExpanded = !open }
            } label: {
                HStack(spacing: S.gap) {
                    Image(systemName: tone.icon)
                        .font(.system(size: S.icon))
                        .foregroundStyle(tone.color)
                        .frame(width: S.icon + 4)
                        .accessibilityHidden(true)
                    let heading = Text(title).phoneFont(S.rowSize, .medium).foregroundStyle(C.text)
                    let detail = Text(checks.summary)
                        .phoneFont(S.detailSize, .medium).monospacedDigit()
                        .foregroundStyle(checks.state == .failed ? C.del : checks.state == .pending ? C.amber : C.soft)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: S.gap) {
                            heading.fixedSize()
                            Spacer(minLength: 0)
                            detail.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: S.gap / 2) {
                            heading
                            detail.fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, S.gap / 2)
                    }
                    if !pullRequest.checks.isEmpty {
                        Image(systemName: open ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(C.faint)
                    }
                }
                .padding(.horizontal, S.gap + 2)
                .frame(minHeight: S.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .disabled(pullRequest.checks.isEmpty)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(title), \(checks.summary)"))
            .accessibilityHint(pullRequest.checks.isEmpty ? "" : open ? "Collapses checks" : "Shows all checks")
            .accessibilityIdentifier("ship.checks.toggle")

            if open && !pullRequest.checks.isEmpty {
                let source = timedGit(for: pullRequest, number: number)
                let measuredAt = now ?? Date()
                ForEach(Array(pullRequest.checks.enumerated()), id: \.offset) { index, check in
                    hairline
                    PhoneShipCheckRow(check: check, duration: source?.checkDuration(at: index, now: measuredAt)) {
                        openURLIfSafe(check.url)
                    }
                }
            }
        }
    }

    private func row<Trailing: View>(icon: String, iconColor: Color, title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: S.gap) {
            Image(systemName: icon)
                .font(.system(size: S.icon))
                .foregroundStyle(iconColor)
                .frame(width: S.icon + 4)
                .accessibilityHidden(true)
            Text(title).phoneFont(S.rowSize, .medium).foregroundStyle(C.text).lineLimit(1)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, S.gap + 2)
        .frame(minHeight: S.rowHeight)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ text: String) -> some View {
        Text(text).phoneFont(S.detailSize).foregroundStyle(C.soft).monospacedDigit().lineLimit(1)
    }

    private var hairline: some View {
        Rectangle().fill(C.line).frame(height: 1).padding(.leading, S.gap * 2 + S.icon + 6)
    }

    private func smallButton(_ title: String, id: String, off: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .phoneFont(13, .semibold)
                .foregroundStyle(C.text)
                .padding(.horizontal, 11)
                .frame(minHeight: S.smallButtonHeight)
                .background(Capsule().fill(C.hover))
                .tapTarget(height: S.smallButtonHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(off)
        .opacity(off ? 0.5 : 1)
        .accessibilityIdentifier(id)
    }

    // MARK: Description and Activity timeline (GitHub iOS + Linear iOS)

    @ViewBuilder private var words: some View {
        if let readFailure {
            failureLine(readFailure, id: "ship.read.error")
            Button { Task { await reload() } } label: {
                Text("Try again").phoneFont(14, .semibold).foregroundStyle(C.accent)
            }
            .buttonStyle(PhonePlainStyle())
            .padding(.top, 6)
            .accessibilityIdentifier("ship.read.retry")
        }
        if let shown, shown.hasPullRequest {
            heading("Description")
            Group {
                if shown.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No description.").phoneFont(S.detailSize).foregroundStyle(C.faint)
                } else {
                    PhoneShipText(text: shown.body)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ship.body")

            let thread = PhoneShip.thread(shown)
            heading(thread.isEmpty ? "Activity" : "Activity · \(thread.count)")
            if shown.cut {
                Text("Older comments and reviews are on GitHub.")
                    .phoneFont(S.captionSize)
                    .foregroundStyle(C.faint)
                    .padding(.bottom, 10)
            }
            if let message = reviewSend.message {
                failureLine(message, id: "ship.review.error")
            } else if reviewSend.busy {
                ProgressView("Asking the agent…")
            } else if let source = reviewSource, let route = reviewRoute,
                      !reading, !busy, !reviewSend.attempted, route.showing(source.key),
                      let offer = source.offer(shown) {
                askForReply(PhoneReviewChoice(offer: offer, details: shown), source: source, route: route)
            }
            if thread.isEmpty {
                Text("No comments or reviews yet.").phoneFont(S.detailSize).foregroundStyle(C.faint)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(thread.enumerated()), id: \.element.id) { index, entry in
                        PhoneShipEntryView(entry: entry, now: now ?? Date(), isLast: index == thread.count - 1)
                    }
                }
            }
        }
    }

    private func askForReply(_ choice: PhoneReviewChoice, source: PhoneReviewSource, route: PhoneReviewRoute) -> some View {
        Button("Ask the agent to answer the review") { reviewChoice = choice }
            .buttonStyle(.bordered)
            .foregroundStyle(C.accent)
            .accessibilityIdentifier("ship.review.ask")
            .confirmationDialog("Send this prompt to a chat?", isPresented: Binding(
                get: { reviewChoice != nil }, set: { if !$0 { reviewChoice = nil } }),
                titleVisibility: .visible, presenting: reviewChoice
            ) { selected in
                ForEach(selected.offer.chats, id: \.chatID) { chat in
                    Button {
                        guard !reviewSend.busy, !reviewSend.attempted, scenePhase == .active else { return }
                        reviewTask = Task {
                            await reviewSend.send(chat, offer: selected.offer, details: selected.details, source: source,
                                active: { scenePhase == .active && !merge.busy && !pushing && !reading && route.showing(source.key) },
                                open: route.open)
                        }
                    } label: { Text(verbatim: "Send to " + PhoneReviewOffer.chatName(chat)) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { selected in
                let target = selected.offer.workspace
                Text(verbatim: target.machine + " · " + target.name + "\n\n" + selected.offer.prompt)
            }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .phoneFont(S.sectionSize, .semibold)
            .foregroundStyle(C.soft)
            .textCase(.uppercase)
            .tracking(0.4)
            .padding(.top, S.sectionTop)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .phoneFont(14, lineHeight: 20)
            .foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, S.gap + 2)
    }

    private func failureLine(_ text: String, id: String) -> some View {
        Text(text)
            .phoneFont(S.detailSize, lineHeight: 18)
            .foregroundStyle(C.del)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, S.gap)
            .accessibilityIdentifier(id)
    }

    // MARK: Pinned bottom action bar (GitHub iOS merge button + quiet options trigger)

    @ViewBuilder private func foot(_ offer: PhoneShipMergeOffer?) -> some View {
        if values.gitHub {
            switch step {
            case .create:
                footerBar {
                    let target = writeTarget
                    let visit = writeVisit
                    bigButton("Create pull request", icon: "arrow.triangle.pull", fill: C.text, ink: C.onText, id: "ship.create",
                              off: !values.connected || busy || (reviewSource != nil && target == nil)) {
                        guard !busy, visit == writeVisit, target == writeTarget,
                              reviewSource == nil || target != nil else { return }
                        formVisit = UUID()
                        formTarget = target
                        draft = PhoneShipSheet.draft(values)
                        formOpen = true
                    }
                }
            case .merge(let off):
                let visit = merge.visit
                let checking = merge.attempted ? "Merging…" : "Checking…"
                let unavailable = reviewSource != nil && offer == nil && !busy && !reading && !merge.attempted && !showingMethods
                footerBar {
                    VStack(alignment: .leading, spacing: 8) {
                        if let off = off ?? (unavailable ? "Refresh Ship to check the branch, review and Mac connection." : nil) {
                            Text(off)
                                .phoneFont(S.captionSize, .medium, lineHeight: 17)
                                .foregroundStyle(C.amber)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("ship.mergeOff")
                        }
                        HStack(spacing: 8) {
                            bigButton(
                                merge.busy ? checking : PhoneShip.mergeLabel(method), icon: "arrow.triangle.merge", fill: C.accent, ink: .white,
                                id: "ship.merge", off: off != nil || !values.connected || busy || merge.attempted
                                    || (reviewSource != nil && offer == nil), busy: merge.busy
                            ) {
                                guard let source = reviewSource, let offer else { return }
                                merge.prepare(offer, visit: visit, source: source, current: { mergeOffer })
                            }
                            Button { showingMethods = true } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .phoneFont(16, .medium)
                                    .foregroundStyle(C.text)
                                    .frame(width: S.buttonHeight, height: S.buttonHeight)
                                    .background(RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous).fill(C.surface))
                                    .overlay(RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous).stroke(C.lineStrong))
                            }
                            .buttonStyle(PhonePlainStyle())
                            .disabled(merge.busy || merge.attempted)
                            .opacity(merge.busy || merge.attempted ? 0.5 : 1)
                            .accessibilityLabel("Merge options")
                            .accessibilityHint("Choose Squash, Merge or Rebase")
                            .accessibilityIdentifier("ship.method.options")
                        }
                    }
                }
            case .merged, .nothingYet:
                EmptyView()
            }
        }
    }

    private func footerBar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, S.side)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(C.bg)
            .overlay(alignment: .top) { Rectangle().fill(C.line).frame(height: 1) }
    }

    private func bigButton(
        _ title: String, icon: String, fill: Color, ink: Color, id: String, off: Bool, busy: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().controlSize(.small).tint(ink)
                } else {
                    Image(systemName: icon)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .phoneFont(S.buttonSize, .semibold)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: S.buttonHeight)
            .background(RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous).fill(fill.opacity(off ? 0.4 : 1)))
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(off)
        .accessibilityIdentifier(id)
    }

    // MARK: What the buttons do

    /// Asks GitHub now (5.7.3), then reads the PR's words (5.7.2). The refresh failing still lets the read try.
    private func reload() async {
        guard values.gitHub, values.connected, !reading else { return }
        let link = reviewSource?.shipLink?.id
        reading = true
        defer { reading = false }
        do {
            try await actions.refresh()
        } catch {
            shipLog.error("refresh_pull_request failed: \(String(describing: error), privacy: .public)")
        }
        do {
            read = try await actions.read()
            readOn = link
            readFailure = nil
        } catch {
            readFailure = "The pull request was not read: \(PhoneCreateError.of(error).message)."
        }
    }

    private func retireWrites(keepDraftTarget: Bool = false) {
        writeVisit = UUID()
        confirmation = nil
        confirmingForce = false
        refusal = nil
        pushFailure = nil
        if !keepDraftTarget { formTarget = nil }
    }

    private func push(_ target: PhoneShipWriteTarget, visit: UUID, force: Bool) {
        guard let source = reviewSource, visit == writeVisit, target == writeTarget, !busy, !formOpen,
              force ? refusal == target : refusal == nil else { return }
        refusal = nil
        pushing = true
        pushFailure = nil
        Task {
            defer { pushing = false }
            do {
                var request = BNPushBranch()
                request.workspaceID = target.workspace.id.workspaceID
                request.force = force
                try await target.send(.pushBranch(request), on: source) {
                    visit == writeVisit && writeTarget == target && !formOpen
                }
                if visit == writeVisit, writeTarget == target { await reload() }
            } catch {
                guard visit == writeVisit, writeTarget == target else { return }
                if !force, (error as? CommandError) == Connection.shipOriginMoved { refusal = target }
                pushFailure = "Push not confirmed. Check this branch on GitHub."
            }
        }
    }

    private func open(_ url: String) { openURLIfSafe(url) }

    /// Only an `https://` link of GitHub opens (5.4 rule 6), and through the link rule of the chat.
    private func openURLIfSafe(_ url: String) {
        guard url.hasPrefix("https://"), let target = URL(string: url).flatMap(SafeLink.init) else { return }
        openURL(target.url)
    }
}

// MARK: Merge options sheet (GitHub iOS Merge Options + Claude iOS picker sheet)

private struct PhoneShipMethodsSheet: View {
    var selected: BNMergeMethod
    var base: String
    var pick: (BNMergeMethod) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Text("Merge options")
                    .phoneFont(S.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .phoneFont(13, .bold)
                            .foregroundStyle(C.soft)
                            .frame(width: S.headButton, height: S.headButton)
                            .background(Circle().fill(C.hover))
                            .tapTarget(width: S.headButton, height: S.headButton)
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Close")
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, S.side - 6)
            .padding(.top, 8)
            .frame(minHeight: S.headHeight)

            VStack(spacing: 0) {
                ForEach(Array(PhoneShip.methods.enumerated()), id: \.element) { index, way in
                    if index > 0 { Rectangle().fill(C.line).frame(height: 1).padding(.leading, S.gap + 4) }
                    Button { pick(way) } label: {
                        HStack(spacing: S.gap) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(PhoneShip.mergeLabel(way))
                                    .phoneFont(S.rowSize, .semibold)
                                    .foregroundStyle(C.text)
                                Text(PhoneShip.methodDetail(way, base: base))
                                    .phoneFont(S.captionSize)
                                    .foregroundStyle(C.soft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            if way == selected {
                                Image(systemName: "checkmark")
                                    .phoneFont(14, .semibold)
                                    .foregroundStyle(C.accent)
                            }
                        }
                        .padding(.horizontal, S.gap + 4)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityAddTraits(way == selected ? .isSelected : [])
                    .accessibilityIdentifier("ship.method.\(PhoneShip.methodName(way).lowercased())")
                }
            }
            .background(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).stroke(C.line))
            .padding(.horizontal, S.side)
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.height(310), .medium])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(S.radius)
        .presentationBackground(C.bg)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.ship.methods")
    }
}

// MARK: A check

struct PhoneShipCheckRow: View {
    var check: BNCheck
    var duration: String?
    var open: () -> Void

    static func look(for state: BNCheckState) -> (icon: String, color: Color, word: String) {
        switch state {
        case .passed: ("checkmark.circle.fill", S.pine, "Passed")
        case .failed: ("xmark.circle.fill", C.del, "Failed")
        case .pending: ("clock.fill", C.amber, "Running")
        case .skipped: ("minus.circle", C.faint, "Skipped")
        case .cancelled: ("slash.circle", C.mute, "Cancelled")
        default: ("questionmark.circle", C.faint, "Unknown")
        }
    }

    var body: some View {
        let look = Self.look(for: check.state)
        let opens = check.url.hasPrefix("https://")
        Button(action: open) {
            HStack(spacing: S.gap) {
                Image(systemName: look.icon)
                    .font(.system(size: 14))
                    .foregroundStyle(look.color)
                    .frame(width: S.icon + 4)
                Text(verbatim: check.name)
                    .phoneFont(14)
                    .foregroundStyle(C.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(look.word)
                    if let duration { Text(verbatim: duration).monospacedDigit() }
                }
                .phoneFont(S.captionSize)
                .foregroundStyle(look.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, duration == nil ? 0 : S.gap / 2)
                if opens {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(C.faint)
                }
            }
            .padding(.horizontal, S.gap + 2)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!opens)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(check.name), \(look.word)" + (duration.map { ", " + $0 } ?? "")))
        .accessibilityAddTraits(opens ? .isLink : [])
        .accessibilityIdentifier("ship.check")
    }
}

// MARK: Activity timeline entry (GitHub iOS + Linear iOS vertical connector rail)

private struct PhoneShipEntryView: View {
    var entry: PhoneShip.Entry
    var now: Date
    var isLast: Bool

    private var tint: Color {
        switch entry.review {
        case "APPROVED"?: S.pine
        case "CHANGES_REQUESTED"?: C.del
        default: C.soft
        }
    }

    private var hasBody: Bool {
        !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                badge
                if !isLast {
                    Rectangle()
                        .fill(C.lineStrong)
                        .frame(width: 1.5)
                        .frame(minHeight: 14, maxHeight: .infinity)
                        .padding(.top, 4)
                }
            }
            .frame(width: S.avatar)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.author.isEmpty ? "ghost" : entry.author)
                        .phoneFont(14, .semibold)
                        .foregroundStyle(C.text)
                    Text(entry.verb)
                        .phoneFont(13.5, entry.review == nil ? .regular : .medium)
                        .foregroundStyle(entry.review == nil ? C.soft : tint)
                    Spacer(minLength: 0)
                    Text(PhoneShip.age(entry.time, now: now))
                        .phoneFont(S.captionSize)
                        .monospacedDigit()
                        .foregroundStyle(C.faint)
                }
                .lineLimit(1)
                if hasBody {
                    PhoneShipText(text: entry.body)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(C.surface))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(C.line))
                }
            }
            .padding(.bottom, isLast ? 0 : 14)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ship.entry")
    }

    @ViewBuilder private var badge: some View {
        if let review = entry.review {
            Image(systemName: review == "APPROVED" ? "checkmark" : review == "CHANGES_REQUESTED" ? "exclamationmark" : "eye")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: S.avatar, height: S.avatar)
                .background(Circle().fill(tint))
        } else {
            Text(verbatim: entry.author.first.map { String($0).uppercased() } ?? "?")
                .phoneFont(12, .semibold)
                .foregroundStyle(C.text)
                .frame(width: S.avatar, height: S.avatar)
                .background(Circle().fill(C.hover))
        }
    }
}

/// Markdown of GitHub, as the chat draws an agent's text: through `ChatText`, the one owner of the link rule.
private struct PhoneShipText: View {
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ChatText.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .agentText(let runs):
                    if case .code(let code)? = runs.first, runs.count == 1 {
                        CodeBlock(code: code)
                    } else {
                        PhoneFlowText(runs: runs).frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .agentList(let items):
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").foregroundStyle(C.faint).accessibilityHidden(true)
                                PhoneFlowText(runs: item).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                default:
                    EmptyView()
                }
            }
        }
    }
}

// MARK: A new pull request (GitHub iOS PR Composer — Close/Title/Create in header above keyboard)

struct PhoneShipDraft: Equatable, Sendable {
    var title: String
    var body: String
    var draft = false

    func request(for workspace: String) -> BNCreatePullRequest {
        var request = BNCreatePullRequest()
        request.workspaceID = workspace
        request.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        request.body = body
        request.draft = draft
        return request
    }
}

/// The form of 5.3: the title of the newest chat and "Made with Bastion.", both to edit, and how many files are not
/// committed (they are not in the PR).
private struct PhoneShipForm: View {
    @Binding var draft: PhoneShipDraft
    var values: PhoneShipValues
    var stale: Bool
    var back: () -> Void
    var create: @MainActor (PhoneShipDraft) async throws -> Void

    @State private var creating = false
    @State private var failure: String?

    private var off: String? {
        stale ? PhoneShipWriteTarget.changed.message : PhoneShip.createOff(title: draft.title, body: draft.body)
    }
    private var createDisabled: Bool { off != nil || creating || !values.connected }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("New pull request")
                    .phoneFont(S.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Button(action: back) {
                        Image(systemName: "chevron.left")
                            .phoneFont(14, .bold)
                            .foregroundStyle(C.soft)
                            .frame(width: S.headButton, height: S.headButton)
                            .background(Circle().fill(C.hover))
                            .tapTarget(width: S.headButton, height: S.headButton)
                    }
                    .buttonStyle(PhonePlainStyle())
                    .disabled(creating)
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("ship.form.back")
                    Spacer(minLength: 0)
                    Button(action: submit) {
                        HStack(spacing: 5) {
                            if creating { ProgressView().controlSize(.mini).tint(C.onText) }
                            Text(creating ? "Creating" : "Create")
                        }
                        .phoneFont(14, .semibold)
                        .foregroundStyle(C.onText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: S.headButton)
                        .background(Capsule().fill(C.text.opacity(createDisabled ? 0.35 : 1)))
                        .tapTarget(height: S.headButton)
                    }
                    .buttonStyle(PhonePlainStyle())
                    .disabled(createDisabled)
                    .accessibilityHint(off ?? "")
                    .accessibilityIdentifier("ship.form.create")
                }
            }
            .padding(.horizontal, S.side - 6)
            .padding(.top, 8)
            .frame(minHeight: S.headHeight)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if stale && !creating {
                        Text(PhoneShipWriteTarget.changed.message)
                            .phoneFont(S.detailSize, lineHeight: 18)
                            .foregroundStyle(C.amber)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ship.form.stale")
                    }
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.branch").accessibilityHidden(true)
                        Text(values.workspace.branch).lineLimit(1).truncationMode(.middle)
                        Text("→").foregroundStyle(C.faint)
                        Text(values.base).fixedSize()
                    }
                    .phoneFont(S.branchSize, mono: true)
                    .foregroundStyle(C.soft)
                    .padding(.horizontal, 9)
                    .frame(minHeight: S.chipHeight)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(C.sunk))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(C.line))

                    VStack(alignment: .leading, spacing: 0) {
                        TextField("Title", text: $draft.title, axis: .vertical)
                            .phoneFont(16, .semibold)
                            .foregroundStyle(C.text)
                            .lineLimit(1...3)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .accessibilityIdentifier("ship.form.title")
                        Rectangle().fill(C.line).frame(height: 1).padding(.leading, 14)
                        TextEditor(text: $draft.body)
                            .phoneFont(15)
                            .foregroundStyle(C.text)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 168)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .accessibilityIdentifier("ship.form.body")
                    }
                    .background(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).fill(C.surface))
                    .overlay(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).stroke(C.line))

                    Toggle(isOn: $draft.draft) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Create as draft").phoneFont(S.rowSize, .medium).foregroundStyle(C.text)
                            Text("Cannot be merged until marked ready on GitHub.").phoneFont(S.captionSize).foregroundStyle(C.soft)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .tint(C.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).fill(C.surface))
                    .overlay(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).stroke(C.line))
                    .accessibilityIdentifier("ship.form.draft")

                    if let git = values.git, git.uncommitted > 0 {
                        Label(
                            git.uncommitted == 1
                                ? "1 file is not committed: it is not in the pull request."
                                : "\(git.uncommitted) files are not committed: they are not in the pull request.",
                            systemImage: "exclamationmark.circle"
                        )
                        .phoneFont(S.detailSize, lineHeight: 18)
                        .foregroundStyle(C.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ship.form.uncommitted")
                    }
                    Text("Bastion pushes \(values.workspace.branch) first, then opens the pull request on GitHub.")
                        .phoneFont(S.captionSize, lineHeight: 18)
                        .foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                    if let failure {
                        Text(failure)
                            .phoneFont(S.detailSize, lineHeight: 18)
                            .foregroundStyle(C.del)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ship.form.error")
                    }
                }
                .padding(.horizontal, S.side)
                .padding(.top, 8)
                .padding(.bottom, S.sectionTop)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ship.form")
    }

    private func submit() {
        guard !createDisabled else { return }
        let submitted = draft
        creating = true
        failure = nil
        Task {
            do {
                try await create(submitted)
            } catch {
                failure = (error as? PhoneCreateError)?.message ?? "Creation not confirmed. Check this branch on GitHub before trying again."
            }
            creating = false
        }
    }
}

private let shipLog = Logger(subsystem: "com.marclamy.bastion", category: "ship")
