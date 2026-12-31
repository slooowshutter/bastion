import AppKit
import BastionKit
import Combine
import SwiftUI

@MainActor
final class GetStartedHome: FlippedView, GSSized {
    private let host: NSHostingController<SetupConnections>
    private var changes: AnyCancellable?

    init(setup: GetStartedView) {
        let access = HomeAccess.shared
        host = NSHostingController(rootView: SetupConnections(tokens: GS.tokens, guided: setup.guided, access: access))
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("getStarted.home")
        addSubview(host.view)
        changes = access.objectWillChange.sink { [weak setup] _ in
            setup?.needsLayout = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat {
        ceil(host.sizeThatFits(in: NSSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    override func layout() {
        super.layout()
        host.view.frame = bounds
    }
}

private struct SetupConnections: View {
    let tokens: StyleTokens
    let guided: Bool
    @ObservedObject var access: HomeAccess

    var body: some View {
        if guided {
            VStack(alignment: .leading, spacing: GS.rowPadY) {
                HStack(spacing: GS.columnPadX) {
                    ForEach(HomeSource.allCases) { source in
                        SetupAppIcon(source: source, connected: access.enabled.contains(source))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, GS.rowPadX)
                VStack(spacing: 0) {
                    ForEach(HomeSource.allCases) { source in
                        if source != HomeSource.allCases.first { Divider() }
                        row(source)
                    }
                }
                .padding(.horizontal, GS.rowPadX)
                .background(tokens.tintShade, in: RoundedRectangle(cornerRadius: GS.rowPadY))
                .overlay(RoundedRectangle(cornerRadius: GS.rowPadY).strokeBorder(tokens.lineShade))
                Label("Optional. Data stays on this Mac. Change access in Settings.", systemImage: "lock.fill")
                    .font(tokens.ui(SidebarMetrics.headingSize)).foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, QuietHomeMetrics.inset)
            }
            .environment(\.colorScheme, .dark)
        } else {
            HomeConnections(tokens: tokens, onboarding: true, access: access)
        }
    }

    private func row(_ source: HomeSource) -> some View {
        let connected = access.enabled.contains(source)
        let issue = access.issues[source]
        let note = switch source {
        case .mail: "Find unanswered requests. Opens Mail."
        case .calendar: "See today’s events and upcoming meetings."
        case .reminders: "Keep track of overdue and upcoming tasks."
        }
        return HStack(spacing: QuietHomeMetrics.inset) {
            VStack(alignment: .leading, spacing: HomeOverviewMetrics.sinceWords) {
                Text(source.name).font(tokens.ui(HomeOverviewMetrics.sinceFont, .semibold)).foregroundStyle(Color(tokens.text))
                Text(issue ?? note)
                    .font(tokens.ui(SidebarMetrics.headingSize))
                    .foregroundStyle(issue == nil ? Color(tokens.soft) : NotionTone.orange.quietDot)
                    .fixedSize(horizontal: false, vertical: true)
                if issue != nil {
                    Button("Privacy settings…") { access.openPrivacy(source) }.buttonStyle(.link)
                }
            }
            Spacer(minLength: 0)
            Button {
                if connected { access.disconnect(source) }
                else { Task { await access.connect(source) } }
            } label: {
                Text(access.asking == source ? "Connecting…" : connected ? "Disconnect" : "Connect")
                    .font(tokens.ui(Quiet.text, .semibold))
                    .foregroundStyle(connected ? Color(tokens.soft) : Color(tokens.text))
                    .padding(.horizontal, GS.rowPadY)
                    .frame(height: Quiet.button)
                    .background(tokens.pressShade, in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(!access.live || access.asking != nil)
            .accessibilityLabel("\(connected ? "Disconnect" : "Connect") \(source.name)")
            .accessibilityIdentifier("home.connect.\(source.id)")
        }
        .padding(.vertical, HomeOverviewMetrics.topGap)
    }
}

/// Read the installed app's artwork without opening it or requesting access.
private struct SetupAppIcon: View {
    let source: HomeSource
    let connected: Bool
    private var appID: String {
        switch source {
        case .mail: "com.apple.mail"
        case .calendar: "com.apple.iCal"
        case .reminders: "com.apple.reminders"
        }
    }

    var body: some View {
        let side = GetStartedCard.art + GS.rowPadX
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: source.symbol).resizable().scaledToFit().foregroundStyle(source.tone.quietDot)
            }
        }
        .frame(width: side, height: side)
        .shadow(color: Color(SettingsMetrics.black, alpha: 0.35), radius: QuietHomeMetrics.inset, y: QuietHomeMetrics.inset)
        .background {
            RadialGradient(colors: [source.tone.quietDot.opacity(0.3), .clear], center: .center, startRadius: 0, endRadius: side)
                .frame(width: 2 * side, height: 2 * side)
        }
        .rotationEffect(.degrees(source == .calendar ? 0 : source == .mail ? -8 : 8))
        .overlay(alignment: .bottomTrailing) {
            if connected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: QuietHomeMetrics.side)).foregroundStyle(Color(nsColor: GS.ink), NotionTone.blue.quietDot)
            }
        }
        .accessibilityHidden(true)
    }
}
