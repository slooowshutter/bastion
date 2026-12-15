import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneAlertSettings: View {
    /// Pin the pairing shown on the Settings row, even across a reconnect.
    struct Target: Identifiable {
        let id = UUID()
        let machine: PhoneMachineRow?
        let link: PhoneMachineLink.ID?

        @MainActor init(_ machine: PhoneMachineRow?, preferences: PhoneAlertPreferences) {
            self.machine = machine
            link = machine.flatMap { $0.link == .connected ? preferences.target($0.id) : nil }
        }
    }

    let target: Target
    let preferences: PhoneAlertPreferences
    let visible: @MainActor () -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var mounted = false
    @State private var reviewActive = false

    private var current: PhoneMachineLink.ID? {
        guard mounted, visible(), let link = target.link, preferences.target(link.source.recordID) == link else { return nil }
        return link
    }

    var body: some View {
        VStack(spacing: H.sectionTop) {
            HStack {
                Text("Agent alerts").phoneFont(20, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") {
                    mounted = false
                    dismiss()
                }
                .phoneFont(16, .semibold).foregroundStyle(C.accent)
                .accessibilityIdentifier("alerts.done")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: H.gap) {
                    if let mac = target.machine {
                        Text(verbatim: "\(mac.machine.name) · this iPhone")
                            .phoneFont(H.sectionSize, .semibold)
                            .accessibilityIdentifier("alerts.machine")
                        Text("These choices filter agent notifications from this Mac on this iPhone only. Allow notifications separately in iOS Settings.")
                            .phoneFont(H.detailSize).foregroundStyle(C.soft)
                        if let current {
                            controls(preferences.state(current))
                            if let reviewLink {
                                reviewControls(preferences.reviews.state(reviewLink))
                            }
                        } else {
                            message(mac.updateLine ?? "Connect to \(mac.machine.name), then reopen Agent alerts.", id: "disconnected")
                        }
                    } else {
                        message("Choose a paired Mac in Settings first.", id: "disconnected")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, M.side + 4)
        .padding(.top, 24)
        .foregroundStyle(C.text)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .onAppear {
            mounted = true
            checkReviews(scenePhase)
            guard let current else { return }
            switch preferences.state(current) {
            case .idle, .confirmed: preferences.refresh(current)
            default: break
            }
        }
        .onChange(of: scenePhase) { _, phase in checkReviews(phase) }
        .onDisappear {
            mounted = false
            reviewActive = false
        }
    }

    private var reviewLink: PhoneMachineLink.ID? {
        guard reviewActive, let current, let machine = target.machine,
              preferences.reviews.matches(machine, link: current) else { return nil }
        return current
    }

    private func checkReviews(_ phase: ScenePhase) {
        reviewActive = phase == .active
        guard let reviewLink else { return }
        switch preferences.reviews.state(reviewLink) {
        case .idle, .confirmed: preferences.reviews.refresh(reviewLink)
        default: break
        }
    }

    @ViewBuilder private func reviewControls(_ state: PhoneReviewAlertPreferences.State) -> some View {
        Text("Pull requests")
            .phoneFont(H.sectionSize, .semibold).accessibilityAddTraits(.isHeader)
            .padding(.top, H.gap)
        Text("Both alerts start off. Choose when this Mac notifies this iPhone about a pull request.")
            .phoneFont(H.detailSize).foregroundStyle(C.soft)
        switch state {
        case .idle: refresh("Check pull request alerts", reviews: true)
        case .loading: message("Checking pull request alerts…", id: "reviews.checking")
        case .confirmed(let selection):
            reviewSwitches(selection)
            refresh("Refresh pull request alerts", reviews: true)
        case .updating(let selection):
            reviewSwitches(selection).disabled(true)
            message("Saving and checking pull request alerts…", id: "reviews.saving")
        case .uncertain:
            message("Couldn’t confirm the pull request alerts on this Mac.", id: "reviews.uncertain")
            refresh("Check pull request alerts again", reviews: true)
        case .unavailable:
            message("Update Bastion on your Mac to change pull request alerts.", id: "reviews.unsupported")
            refresh("Check pull request alerts again", reviews: true)
        }
    }

    private func reviewSwitches(_ selection: PhoneReviewAlertPreferences.Selection) -> some View {
        func review(_ name: String, _ kind: PhoneReviewAlertPreferences.Kind) -> some View {
            alertToggle(name, id: "reviews.\(kind.rawValue)", enabled: selection.enabled(kind)) { value in
                guard reviewLink == selection.link else { return }
                preferences.reviews.change(kind, enabled: value, from: selection)
            }
        }
        return card {
            review("Ready to merge", .readyToMerge)
            PhoneHairline()
            review("Merged", .merged)
        }
    }

    @ViewBuilder private func controls(_ state: PhoneAlertPreferences.State) -> some View {
        switch state {
        case .idle: refresh("Check alerts")
        case .loading: message("Checking alerts…", id: "checking")
        case .confirmed(let selection):
            switches(selection)
            refresh("Refresh")
        case .updating(let selection):
            switches(selection).disabled(true)
            message("Saving and checking alerts…", id: "saving")
        case .uncertain:
            message("Couldn’t confirm the settings on this Mac.", id: "uncertain")
            refresh("Try again")
        case .unavailable:
            message("Update Bastion on your Mac to change agent alerts.", id: "unsupported")
            refresh("Try again")
        }
    }

    private func switches(_ selection: PhoneAlertPreferences.Selection) -> some View {
        card {
            option("Needs you", .needsYou, selection)
            PhoneHairline()
            option("Stopped", .failed, selection)
            PhoneHairline()
            option("Finished", .finished, selection)
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: H.gap, content: content)
            .padding(M.cardInside)
            .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
    }

    private func option(_ name: String, _ kind: ChatNotification.Kind, _ selection: PhoneAlertPreferences.Selection) -> some View {
        alertToggle(name, id: kind.rawValue, enabled: selection.enabled(kind)) { enabled in
            guard current == selection.link else { return }
            preferences.change(kind, enabled: enabled, from: selection)
        }
    }

    private func alertToggle(_ name: String, id: String, enabled: Bool, change: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { enabled }, set: { change($0) })) {
            Text(name).phoneFont(H.rowSize, .medium).fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch).tint(C.accent)
        .frame(minHeight: M.tap)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityIdentifier("alerts.\(id)")
    }

    private func message(_ text: String, id: String) -> some View {
        Text(verbatim: text).phoneFont(H.rowSize).accessibilityIdentifier("alerts.\(id)")
    }

    private func refresh(_ title: String, reviews: Bool = false) -> some View {
        Button(title) {
            if reviews {
                guard let reviewLink else { return }
                preferences.reviews.refresh(reviewLink)
            } else if let current {
                preferences.refresh(current)
            }
        }
        .phoneFont(H.rowSize, .semibold).foregroundStyle(C.accent)
        .frame(minHeight: M.tap)
        .accessibilityIdentifier(reviews ? "alerts.reviews.refresh" : "alerts.refresh")
    }
}
