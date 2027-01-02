import BastionKit
import SwiftUI

enum PhoneHomeStatus: Equatable {
    case connecting, offline, unreachable, refused, unavailable, storage, unverified

    var title: String {
        switch self {
        case .connecting: "Connecting to your Mac…"
        case .offline: "Tailscale isn’t connected"
        case .unreachable: "Can’t reach your Mac"
        case .refused: "Your Mac didn’t allow access"
        case .unavailable: "This iPhone isn’t paired yet"
        case .storage: "Can’t open secure storage"
        case .unverified: "Couldn’t verify your Mac"
        }
    }

    var detail: String {
        switch self {
        case .connecting: "Your workspaces will appear here."
        case .offline: "Turn on Tailscale on this iPhone. If another VPN is active, it may be blocking the connection."
        case .unreachable: "Check that your Mac is awake and connected to Tailscale. Another VPN may be blocking the connection."
        case .refused: "Make sure this iPhone is using the same Tailscale account as your Mac and has access."
        case .unavailable: "Tailscale is on. To pair manually, choose Add a phone in Bastion on your Mac."
        case .storage: "Unlock this iPhone and try again."
        case .unverified: "Check that you’re on the right Tailscale network."
        }
    }

    static func saved(_ hosts: [PhoneHost]) -> Self? {
        guard !hosts.isEmpty else { return nil }
        if hosts.allSatisfy({ $0.row == .noTailnet }) { return .offline }
        if hosts.allSatisfy({ $0.row == .unreachable || $0.row == .noTailnet }) { return .unreachable }
        if hosts.allSatisfy({ $0.row == .forbidden }) { return .refused }
        return nil
    }
}

struct PhoneHomeConnection: View {
    private typealias C = PhoneTheme.Color
    private typealias H = PhoneTheme.Home
    let status: PhoneHomeStatus
    let retry: @MainActor () -> Void
    var manual: (@MainActor () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            HStack(spacing: H.gap) {
                if status == .connecting {
                    ProgressView().accessibilityHidden(true)
                } else {
                    Image(systemName: status == .offline ? "network.slash" : "desktopcomputer.trianglebadge.exclamationmark")
                        .foregroundStyle(C.soft)
                        .accessibilityHidden(true)
                }
                Text(status.title).phoneFont(H.sectionSize, .semibold)
                    .foregroundStyle(C.text)
                    .accessibilityIdentifier("home.connection.title")
            }
            Text(status.detail)
                .phoneFont(H.summarySize, lineHeight: 22)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
            if status != .connecting {
                HStack {
                    Button(action: retry) {
                        Label("Try again", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(C.text)
                            .padding(.horizontal, H.gap)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .background(Capsule().fill(C.hover))
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityIdentifier("home.connection.retry")
                    if let manual {
                        Spacer()
                        Button("Other options", action: manual)
                            .font(.subheadline)
                            .foregroundStyle(C.soft)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .accessibilityIdentifier("home.connection.options")
                    }
                }
            }
        }
        .padding(PhoneTheme.Metric.side)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.connection")
        .padding(.top, H.sectionTop)
    }
}
