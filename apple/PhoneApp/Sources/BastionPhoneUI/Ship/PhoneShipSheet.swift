import BastionKit
import os
import SwiftUI

// The Ship sheet: a workspace's pull request on the phone (CONTRACTS-6.md 5.2 to 5.7), in the Drawer design's
// `PRSheet` (d1-claude.tsx). Its state and checks from the `git:` stream, its words from `read_pull_request`, asked
// again each time the app comes to the front; Push, Create pull request, and Merge with a confirmation.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Ship

extension PhoneTheme {
    enum Ship {
        static let side: CGFloat = 20
        static let headHeight: CGFloat = 56
        static let titleSize: CGFloat = 17
        static let nameSize: CGFloat = 18
        static let branchSize: CGFloat = 12.5
        static let badge: CGFloat = 40
        static let chipSize: CGFloat = 12.5
        static let chipHeight: CGFloat = 24
        static let cardRadius: CGFloat = 16
        static let rowHeight: CGFloat = 48
        static let rowSize: CGFloat = 15
        static let detailSize: CGFloat = 13
        static let sectionSize: CGFloat = 15
        static let sectionTop: CGFloat = 24
        static let gap: CGFloat = 12
        static let icon: CGFloat = 17
        static let trackDot: CGFloat = 22
        static let trackLabel: CGFloat = 11.5
        static let buttonHeight: CGFloat = 50
        static let buttonRadius: CGFloat = 16
        static let buttonSize: CGFloat = 16
        static let smallButtonHeight: CGFloat = 32
        static let avatar: CGFloat = 28
        static let mergedCircle: CGFloat = 64
        static let radius: CGFloat = 24
    }
}

struct PhoneShipSheet: View {
    var values: PhoneShipValues
    var actions: PhoneShipActions
    /// The pictures: what `read_pull_request` gave, drawn with no ask, at `now`.
    var details: BNPullRequestDetails?
    var now: Date?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    @State private var read: BNPullRequestDetails?
    @State private var reading = false
    @State private var readFailure: String?
    @State private var method: BNMergeMethod = .squash
    @State private var confirmingMerge = false
    @State private var merging = false
    @State private var mergeFailure: String?
    @State private var pushing = false
    @State private var pushFailure: String?
    /// The last push was refused because origin moved (5.2): "Push with force" shows.
    @State private var canForce = false
    @State private var confirmingForce = false
    /// The form of a new PR shows, with its draft. Not an optional draft: the form's task still reads it after a
    /// Create closed it.
    @State private var formOpen: Bool
    @State private var draft: PhoneShipDraft

    /// `formOpen`: the pictures, with the form of a new PR open.
    init(values: PhoneShipValues, actions: PhoneShipActions = PhoneShipActions(), details: BNPullRequestDetails? = nil, now: Date? = nil, formOpen: Bool = false) {
        self.values = values
        self.actions = actions
        self.details = details
        self.now = now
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
    private var busy: Bool { merging || pushing }

    var body: some View {
        VStack(spacing: 0) {
            if formOpen {
                PhoneShipForm(
                    draft: $draft, values: values, back: { formOpen = false },
                    create: { title, body, isDraft in
                        _ = try await actions.create(title, body, isDraft)
                        formOpen = false
                        await reload()
                    })
            } else {
                head
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .padding(.horizontal, S.side)
                        .padding(.bottom, S.sectionTop)
                }
                .scrollIndicators(.hidden)
                .refreshable { await reload() }
                foot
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
        // 5.7.3: the app comes to the front, GitHub is asked now.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, details == nil { Task { await reload() } }
        }
        // A sheet opened while the host was away reads once it is back.
        .onChange(of: values.connected) { _, connected in
            if connected, details == nil { Task { await reload() } }
        }
        .confirmationDialog(
            pullRequest.map { PhoneShip.mergeQuestion(method, number: $0.number, base: values.base) } ?? "",
            isPresented: $confirmingMerge, titleVisibility: .visible
        ) {
            Button(PhoneShip.mergeLabel(method)) { merge() }
                .accessibilityIdentifier("ship.merge.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(PhoneShip.methodDetail(method, base: values.base)) GitHub merges it now; the app cannot undo it.")
        }
        .confirmationDialog("Push with force?", isPresented: $confirmingForce, titleVisibility: .visible) {
            Button("Push with force", role: .destructive) { push(force: true) }
                .accessibilityIdentifier("ship.push.force.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The commits of origin that this branch does not have are replaced. Only a commit this branch saw is replaced.")
        }
    }

    // MARK: The head

    private var head: some View {
        HStack(spacing: S.gap) {
            Text(pullRequest.map { "Pull request #\($0.number)" } ?? "Pull request")
                .phoneFont(S.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("ship.title")
            Spacer(minLength: 0)
            if reading {
                ProgressView().controlSize(.small).tint(C.soft).accessibilityLabel("Reading the pull request")
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .phoneFont(14, .bold)
                    .foregroundStyle(C.soft)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(C.hover))
                    .tapTarget(width: 30, height: 30)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Close")
            .accessibilityIdentifier("ship.close")
        }
        .padding(.horizontal, S.side)
        .padding(.top, 8)
        .frame(minHeight: S.headHeight)
    }

    // MARK: The content

    @ViewBuilder private var content: some View {
        identity
        if !values.gitHub {
            note("Pull requests need a GitHub origin for this project, and a GitHub login for its organization. Add them on your Mac, in the project's settings.")
                .accessibilityIdentifier("ship.noGitHub")
        } else {
            if step == .merged, let pullRequest {
                merged(pullRequest)
            } else {
                PhoneShipTrack(at: PhoneShip.track(step)).padding(.top, S.gap + 4)
            }
            status
            if case .merge(let off) = step, let pullRequest { mergeChoice(pullRequest, off: off) }
            if case .nothingYet = step, git != nil {
                note("No commit to propose yet. When the agent commits its work, Create pull request shows here.")
            }
            if !values.connected {
                note("Waiting for \(PhoneCreateError.hostName(values.workspace.machine.name)) to connect.")
                    .accessibilityIdentifier("ship.offline")
            }
            if let ended = values.gitEnded { failureLine(ended, id: "ship.gitEnded") }
            if readFailure == nil, let prError = git?.prError, !prError.isEmpty { failureLine(prError, id: "ship.prError") }
            if let pushFailure { failureLine(pushFailure, id: "ship.push.error") }
            if let mergeFailure { failureLine(mergeFailure, id: "ship.merge.error") }
            words
        }
    }

    private var identity: some View {
        HStack(spacing: S.gap) {
            PhoneProjectBadge(projectID: values.projectID, size: S.badge)
            VStack(alignment: .leading, spacing: 3) {
                Text(values.workspace.name).phoneFont(S.nameSize, .semibold).foregroundStyle(C.text).lineLimit(1)
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").accessibilityHidden(true)
                    Text(values.workspace.branch).lineLimit(1).truncationMode(.middle)
                    Text("→").font(.system(size: S.branchSize))
                    Text(values.base).lineLimit(1).fixedSize()
                }
                .phoneFont(S.branchSize, mono: true)
                .foregroundStyle(C.soft)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(values.workspace.branch) into \(values.base)")
            }
            Spacer(minLength: 0)
            if let pullRequest { stateChip(pullRequest.state) }
        }
        .padding(.top, 4)
    }

    private func stateChip(_ state: BNPullRequestState) -> some View {
        let color: Color =
            switch state {
            case .open: C.add
            case .merged: C.merged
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

    private func merged(_ pullRequest: BNPullRequest) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: S.mergedCircle, height: S.mergedCircle)
                .background(Circle().fill(C.merged))
                .accessibilityHidden(true)
            Text("Merged into \(values.base)").phoneFont(22, .semibold).foregroundStyle(C.text).padding(.top, 8)
            Text("The workspace stays until you archive it on your Mac.")
                .phoneFont(S.detailSize)
                .foregroundStyle(C.soft)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, S.sectionTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ship.merged")
    }

    // MARK: Changes, pushes and checks

    private var status: some View {
        VStack(spacing: 0) {
            row(icon: "plus.forwardslash.minus", title: "Changes") {
                HStack(spacing: 8) {
                    if let git, git.ahead > 0 { detail(git.ahead == 1 ? "1 commit" : "\(git.ahead) commits") }
                    // A host that has not counted the lines yet sends none: no "+0 −0".
                    if values.workspace.added > 0 || values.workspace.removed > 0 {
                        HStack(spacing: 6) {
                            Text("+\(PhoneFormat.count(values.workspace.added))").foregroundStyle(C.add)
                            Text("−\(PhoneFormat.count(values.workspace.removed))").foregroundStyle(C.del)
                        }
                        .phoneFont(S.detailSize, mono: true)
                    } else if (git?.ahead ?? 0) == 0 {
                        detail(step == .merged ? "In \(values.base)" : "None yet")
                    }
                }
            }
            if let git, git.uncommitted > 0 {
                line
                row(icon: "pencil.line", title: "Not committed") {
                    detail(git.uncommitted == 1 ? "1 file" : "\(git.uncommitted) files")
                }
                .accessibilityIdentifier("ship.uncommitted")
            }
            if let git, git.unpushed > 0, step != .merged {
                line
                row(icon: "arrow.up.circle", title: "Not pushed") {
                    HStack(spacing: 8) {
                        detail(git.unpushed == 1 ? "1 commit" : "\(git.unpushed) commits")
                        smallButton(pushing ? "Pushing…" : canForce ? "Push with force…" : "Push", id: "ship.push", off: busy || !values.connected) {
                            if canForce { confirmingForce = true } else { push(force: false) }
                        }
                    }
                }
            }
            if let git, git.behind > 0, step != .merged {
                line
                row(icon: "arrow.down.circle", title: "Behind \(values.base)") {
                    detail(git.behind == 1 ? "1 commit" : "\(git.behind) commits")
                }
            }
            if let pullRequest, PhoneShip.isOpen(pullRequest) || pullRequest.state == .closed {
                if let review = PhoneShip.reviewWord(pullRequest.reviewDecision) {
                    line
                    row(icon: "person.crop.circle.badge.checkmark", title: "Review") {
                        Text(review)
                            .phoneFont(S.detailSize, .medium)
                            .foregroundStyle(pullRequest.reviewDecision == "APPROVED" ? C.add : pullRequest.reviewDecision == "CHANGES_REQUESTED" ? C.del : C.amber)
                    }
                    .accessibilityIdentifier("ship.review")
                }
                if pullRequest.conflicts {
                    line
                    row(icon: "exclamationmark.triangle", title: "Conflicts") { detail("with \(values.base)") }
                }
                checks(pullRequest)
            }
        }
        .background(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: S.cardRadius, style: .continuous).stroke(C.line))
        .padding(.top, S.sectionTop)
    }

    @ViewBuilder private func checks(_ pullRequest: BNPullRequest) -> some View {
        if let summary = PhoneShip.checksLine(pullRequest) {
            line
            row(icon: "checklist", title: "Checks") { detail(summary) }
            ForEach(Array(pullRequest.checks.enumerated()), id: \.offset) { _, check in
                PhoneShipCheckRow(check: check) { open(check.url) }
            }
        }
    }

    private func row<Trailing: View>(icon: String, title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: S.gap) {
            Image(systemName: icon)
                .font(.system(size: S.icon - 1))
                .foregroundStyle(C.soft)
                .frame(width: S.icon + 4)
                .accessibilityHidden(true)
            Text(title).phoneFont(S.rowSize).foregroundStyle(C.text).lineLimit(1)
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

    private var line: some View {
        Rectangle().fill(C.line).frame(height: 1).padding(.leading, S.gap * 2 + S.icon + 6)
    }

    private func smallButton(_ title: String, id: String, off: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .phoneFont(13.5, .semibold)
                .foregroundStyle(C.text)
                .padding(.horizontal, 12)
                .frame(minHeight: S.smallButtonHeight)
                .background(Capsule().fill(C.hover))
                .tapTarget(height: S.smallButtonHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(off)
        .opacity(off ? 0.5 : 1)
        .accessibilityIdentifier(id)
    }

    // MARK: The merge

    private func mergeChoice(_ pullRequest: BNPullRequest, off: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Merge")
            HStack(spacing: 6) {
                ForEach(PhoneShip.methods, id: \.self) { way in
                    Button { method = way } label: {
                        Text(PhoneShip.methodName(way))
                            .phoneFont(14, method == way ? .semibold : .regular)
                            .foregroundStyle(method == way ? C.onText : C.text)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(Capsule().fill(method == way ? C.text : C.hover))
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityAddTraits(method == way ? .isSelected : [])
                    .accessibilityIdentifier("ship.method.\(PhoneShip.methodName(way).lowercased())")
                }
            }
            .disabled(merging)
            Text(off ?? PhoneShip.methodDetail(method, base: values.base))
                .phoneFont(S.detailSize, lineHeight: 18)
                .foregroundStyle(off == nil ? C.soft : C.amber)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(off == nil ? "ship.method.detail" : "ship.mergeOff")
        }
    }

    // MARK: The words of GitHub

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
            VStack(alignment: .leading, spacing: 10) {
                if !shown.title.isEmpty {
                    Text(verbatim: shown.title)
                        .phoneFont(16, .semibold)
                        .foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ship.prTitle")
                }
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
                    .phoneFont(S.detailSize)
                    .foregroundStyle(C.faint)
                    .padding(.bottom, 10)
            }
            if thread.isEmpty {
                Text("No comment or review yet.").phoneFont(S.detailSize).foregroundStyle(C.faint)
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(thread) { entry in PhoneShipEntryView(entry: entry, now: now ?? Date()) }
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .phoneFont(S.sectionSize, .semibold)
            .foregroundStyle(C.text)
            .padding(.top, S.sectionTop)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .phoneFont(14, lineHeight: 20)
            .foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, S.gap + 4)
    }

    private func failureLine(_ text: String, id: String) -> some View {
        Text(text)
            .phoneFont(S.detailSize, lineHeight: 18)
            .foregroundStyle(C.del)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, S.gap)
            .accessibilityIdentifier(id)
    }

    // MARK: The foot

    @ViewBuilder private var foot: some View {
        let url = pullRequest?.url ?? ""
        let showsGitHub = url.hasPrefix("https://")
        let main = mainButton
        if values.gitHub && (showsGitHub || main != nil) {
            HStack(spacing: 8) {
                if showsGitHub {
                    Button { open(url) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.up.right").foregroundStyle(C.text)
                            Text("GitHub")
                        }
                        .phoneFont(15.5, .medium)
                        .foregroundStyle(C.text)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: main == nil ? .infinity : nil, minHeight: S.buttonHeight)
                        .background(RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous).fill(C.hover))
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Open on GitHub")
                    .accessibilityIdentifier("ship.github")
                }
                if let main { main }
            }
            .padding(.horizontal, S.side)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(C.bg)
            .overlay(alignment: .top) { Rectangle().fill(C.line).frame(height: 1) }
        }
    }

    private var mainButton: AnyView? {
        switch step {
        case .create:
            return AnyView(
                bigButton("Create pull request", icon: "arrow.triangle.pull", fill: C.text, ink: C.onText, id: "ship.create", off: !values.connected || busy) {
                    openForm()
                })
        case .merge(let off):
            let label = merging ? "Merging…" : PhoneShip.mergeLabel(method)
            return AnyView(
                bigButton(label, icon: "arrow.triangle.merge", fill: C.add, ink: .white, id: "ship.merge", off: off != nil || !values.connected || busy, busy: merging) {
                    mergeFailure = nil
                    confirmingMerge = true
                })
        case .merged, .nothingYet:
            return nil
        }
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
        reading = true
        defer { reading = false }
        do {
            try await actions.refresh()
        } catch {
            shipLog.error("refresh_pull_request failed: \(String(describing: error), privacy: .public)")
        }
        do {
            read = try await actions.read()
            readFailure = nil
        } catch {
            readFailure = "The pull request was not read: \(PhoneCreateError.of(error).message)."
        }
    }

    private func merge() {
        guard !merging else { return }
        merging = true
        mergeFailure = nil
        let way = method
        Task {
            do {
                _ = try await actions.merge(way)
            } catch {
                mergeFailure = "Not merged: \(PhoneCreateError.of(error).message)."
            }
            merging = false
            await reload()
        }
    }

    private func push(force: Bool) {
        guard !pushing else { return }
        pushing = true
        pushFailure = nil
        Task {
            var pushed = false
            do {
                try await actions.push(force)
                canForce = false
                pushed = true
            } catch {
                // 5.2: origin moved. The code alone offers the force, its words say why.
                let refusal = error as? CommandError
                canForce = refusal?.code == .failedPrecondition && !force
                pushFailure = "Not pushed: \(PhoneCreateError.of(error).message)."
            }
            pushing = false
            if pushed { await reload() }
        }
    }

    private func openForm() {
        draft = PhoneShipSheet.draft(values)
        formOpen = true
    }

    /// Only an `https://` link of GitHub opens (5.4 rule 6), and through the link rule of the chat.
    private func open(_ url: String) {
        guard url.hasPrefix("https://"), let target = URL(string: url).flatMap(SafeLink.init) else { return }
        openURL(target.url)
    }
}

// MARK: The track

/// Build, PR, Review, Merge: where the work is, from a branch to its base.
private struct PhoneShipTrack: View {
    var at: Int

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(PhoneShip.trackLabels.enumerated()), id: \.offset) { index, label in
                let done = at > index
                let now = at == index
                VStack(spacing: 6) {
                    ZStack {
                        Circle().fill(done ? C.add : now ? C.text : C.hover)
                        if done {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                        } else {
                            Circle().fill(now ? C.onText : C.faint).frame(width: 6, height: 6)
                        }
                    }
                    .frame(width: S.trackDot, height: S.trackDot)
                    Text(label).phoneFont(S.trackLabel, .medium).foregroundStyle(now ? C.text : C.soft)
                }
                .frame(width: 52)
                if index < PhoneShip.trackLabels.count - 1 {
                    Capsule().fill(done ? C.add : C.lineStrong).frame(height: 2).padding(.top, S.trackDot / 2 - 1).padding(.horizontal, -8)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            at >= PhoneShip.trackLabels.count ? "Merged" : "Step \(at + 1) of \(PhoneShip.trackLabels.count): \(PhoneShip.trackLabels[at])")
        .accessibilityIdentifier("ship.track")
    }
}

// MARK: A check

private struct PhoneShipCheckRow: View {
    var check: BNCheck
    var open: () -> Void

    private var look: (icon: String, color: Color, word: String) {
        switch check.state {
        case .passed: ("checkmark.circle.fill", C.add, "Passed")
        case .failed: ("xmark.circle.fill", C.del, "Failed")
        case .pending: ("clock.fill", C.amber, "Running")
        case .skipped: ("minus.circle", C.faint, "Skipped")
        case .cancelled: ("slash.circle", C.mute, "Cancelled")
        default: ("questionmark.circle", C.faint, "Unknown")
        }
    }

    var body: some View {
        let look = look
        let opens = check.url.hasPrefix("https://")
        Button(action: open) {
            HStack(spacing: S.gap) {
                Image(systemName: look.icon).font(.system(size: 15)).foregroundStyle(look.color).frame(width: S.icon + 4)
                Text(verbatim: check.name).phoneFont(14).foregroundStyle(C.body).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(look.word).phoneFont(12.5).foregroundStyle(look.color)
                if opens { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(C.faint) }
            }
            .padding(.horizontal, S.gap + 2)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!opens)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(check.name), \(look.word)"))
        .accessibilityAddTraits(opens ? .isLink : [])
        .accessibilityIdentifier("ship.check")
    }
}

// MARK: A comment or a review

private struct PhoneShipEntryView: View {
    var entry: PhoneShip.Entry
    var now: Date

    private var tint: Color {
        switch entry.review {
        case "APPROVED"?: C.add
        case "CHANGES_REQUESTED"?: C.del
        default: C.soft
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(verbatim: entry.author.first.map { String($0).uppercased() } ?? "?")
                .phoneFont(13, .semibold)
                .foregroundStyle(C.text)
                .frame(width: S.avatar, height: S.avatar)
                .background(Circle().fill(C.hover))
                .overlay(alignment: .bottomTrailing) {
                    if entry.review != nil {
                        Image(systemName: entry.review == "APPROVED" ? "checkmark" : entry.review == "CHANGES_REQUESTED" ? "exclamationmark" : "eye")
                            .font(.system(size: 7.5, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 13, height: 13)
                            .background(Circle().fill(tint))
                            .offset(x: 3, y: 3)
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.author.isEmpty ? "ghost" : entry.author).phoneFont(14, .semibold).foregroundStyle(C.text)
                    Text(entry.verb).phoneFont(14).foregroundStyle(entry.review == nil ? C.soft : tint)
                    Spacer(minLength: 0)
                    Text(PhoneShip.age(entry.time, now: now)).phoneFont(12.5).monospacedDigit().foregroundStyle(C.faint)
                }
                .lineLimit(1)
                if !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    PhoneShipText(text: entry.body)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ship.entry")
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

// MARK: A new pull request (5.3)

struct PhoneShipDraft: Equatable, Sendable {
    var title: String
    var body: String
    var draft = false
}

/// The form of 5.3: the title of the newest chat and "Made with Bastion.", both to edit, and how many files are not
/// committed (they are not in the PR).
private struct PhoneShipForm: View {
    @Binding var draft: PhoneShipDraft
    var values: PhoneShipValues
    var back: () -> Void
    var create: @MainActor (String, String, Bool) async throws -> Void

    @State private var creating = false
    @State private var failure: String?

    private var off: String? { PhoneShip.createOff(title: draft.title, body: draft.body) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                PhoneBackButton(action: back).disabled(creating).accessibilityIdentifier("ship.form.back")
                Text("New pull request").phoneFont(S.titleSize, .semibold).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            .frame(minHeight: S.headHeight)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.branch").accessibilityHidden(true)
                        Text(values.workspace.branch).lineLimit(1).truncationMode(.middle)
                        Text("→")
                        Text(values.base).fixedSize()
                    }
                    .phoneFont(S.branchSize, mono: true)
                    .foregroundStyle(C.soft)
                    label("Title")
                    TextField("Title", text: $draft.title, axis: .vertical)
                        .phoneFont(16)
                        .foregroundStyle(C.text)
                        .lineLimit(1...3)
                        .textFieldStyle(.plain)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(C.surface))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(C.lineStrong))
                        .accessibilityIdentifier("ship.form.title")
                    label("Description")
                    TextEditor(text: $draft.body)
                        .phoneFont(15)
                        .foregroundStyle(C.text)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 160)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(C.surface))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(C.lineStrong))
                        .accessibilityIdentifier("ship.form.body")
                    Toggle(isOn: $draft.draft) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Draft").phoneFont(15, .medium).foregroundStyle(C.text)
                            Text("GitHub does not merge a draft until it is marked ready.").phoneFont(S.detailSize).foregroundStyle(C.soft)
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(C.accent)
                    .padding(.top, 8)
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
                        .padding(.top, 8)
                        .accessibilityIdentifier("ship.form.uncommitted")
                    }
                    Text("Bastion pushes \(values.workspace.branch) first, then opens the pull request on GitHub.")
                        .phoneFont(S.detailSize, lineHeight: 18)
                        .foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                    if let failure {
                        Text(failure)
                            .phoneFont(S.detailSize, lineHeight: 18)
                            .foregroundStyle(C.del)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ship.form.error")
                    }
                }
                .padding(.horizontal, S.side)
                .padding(.bottom, S.sectionTop)
            }
            .scrollDismissesKeyboard(.interactively)
            Button(action: submit) {
                HStack(spacing: 8) {
                    if creating { ProgressView().controlSize(.small).tint(C.onText) } else { Image(systemName: "arrow.triangle.pull") }
                    Text(creating ? "Creating…" : draft.draft ? "Create draft pull request" : "Create pull request")
                }
                .phoneFont(S.buttonSize, .semibold)
                .foregroundStyle(C.onText)
                .frame(maxWidth: .infinity, minHeight: S.buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: S.buttonRadius, style: .continuous)
                        .fill(C.text.opacity(off != nil || !values.connected ? 0.4 : 1)))
            }
            .buttonStyle(PhonePlainStyle())
            .disabled(off != nil || creating || !values.connected)
            .padding(.horizontal, S.side)
            .padding(.vertical, 10)
            .accessibilityHint(off ?? "")
            .accessibilityIdentifier("ship.form.create")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ship.form")
    }

    private func label(_ text: String) -> some View {
        Text(text).phoneFont(S.detailSize, .semibold).foregroundStyle(C.soft).padding(.top, 10)
    }

    private func submit() {
        guard off == nil, !creating else { return }
        creating = true
        failure = nil
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await create(title, draft.body, draft.draft)
            } catch {
                failure = "No pull request was made: \(PhoneCreateError.of(error).message)."
            }
            creating = false
        }
    }
}

private let shipLog = Logger(subsystem: "com.marclamy.bastion", category: "ship")
