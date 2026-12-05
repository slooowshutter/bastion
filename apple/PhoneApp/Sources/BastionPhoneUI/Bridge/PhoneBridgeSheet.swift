import BastionKit
import SwiftUI

// Part 26 (CONTRACTS-26.md section 7): PhoneBridgeSheet lets the owner enable
// Phone Bridge, keep the screen awake while open, connect all or individual
// iPhone apps, and see recent Mac-agent queries.

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias W = PhoneTheme.Workspaces
private typealias M = PhoneTheme.Machines

struct PhoneBridgeSheet: View {
    @Bindable var bridge: PhoneBridgeManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusBanner
                    masterControls
                    sourcesSection
                    if !bridge.recentActivity.isEmpty {
                        activitySection
                    }
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.bottom, W.listBottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .preferredColorScheme(.dark)
        .task { await bridge.refreshPermissions() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.phoneBridge")
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("This iPhone")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Done") { dismiss() }
                .phoneFont(N.cancelSize, .medium)
                .foregroundStyle(C.soft)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("phoneBridge.done")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }

    private var statusBanner: some View {
        let on = bridge.config.enabled
        let count = bridge.config.enabledSources.count
        return HStack(spacing: 10) {
            PhoneDot(color: on ? C.add : C.mute, size: 8, pulses: on && !bridge.activeHostIDs.isEmpty)
            VStack(alignment: .leading, spacing: 2) {
                Text(on ? "Phone Bridge is on" : "Phone Bridge is off")
                    .phoneFont(W.nameSize, .semibold)
                    .foregroundStyle(C.text)
                Text(
                    on
                        ? "\(count) \(count == 1 ? "app" : "apps") shared · Keep Bastion open for live Mac agent queries"
                        : "Let Mac agents read & control the iPhone apps you turn on below."
                )
                .phoneFont(W.detailSize)
                .foregroundStyle(C.mute)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(C.bg.opacity(0.65)))
    }

    private var masterControls: some View {
        VStack(spacing: 0) {
            Toggle(
                isOn: Binding(
                    get: { bridge.config.enabled },
                    set: { bridge.setEnabled($0) }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let Mac agents query this iPhone")
                        .phoneFont(W.nameSize, .medium)
                        .foregroundStyle(C.text)
                    Text("Exposes enabled apps to your paired Macs")
                        .phoneFont(W.detailSize)
                        .foregroundStyle(C.mute)
                }
            }
            .tint(C.add)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityIdentifier("phoneBridge.masterToggle")

            PhoneHairline()

            Toggle(
                isOn: Binding(
                    get: { bridge.config.keepAwake },
                    set: { bridge.setKeepAwake($0) }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep screen awake while open")
                        .phoneFont(W.nameSize, .medium)
                        .foregroundStyle(C.text)
                    Text("Prevents iOS sleep while Bridge is on")
                        .phoneFont(W.detailSize)
                        .foregroundStyle(C.mute)
                }
            }
            .tint(C.add)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityIdentifier("phoneBridge.keepAwake")
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(C.bg.opacity(0.65)))
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("iPhone Apps & Sensors")
                    .phoneFont(W.detailSize, .semibold)
                    .foregroundStyle(C.soft)
                Spacer()
                Button {
                    Task { await bridge.connectAll() }
                } label: {
                    Text(bridge.connectingAll ? "Connecting…" : "Connect All")
                        .phoneFont(W.detailSize, .semibold)
                        .foregroundStyle(C.bg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(C.text))
                }
                .disabled(bridge.connectingAll)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("phoneBridge.connectAll")
            }

            VStack(spacing: 0) {
                ForEach(Array(PhoneSource.allCases.enumerated()), id: \.element.id) { idx, source in
                    if idx > 0 { PhoneHairline() }
                    sourceRow(source)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(C.bg.opacity(0.65)))
        }
    }

    private func sourceRow(_ source: PhoneSource) -> some View {
        let perm = bridge.permissions[source] ?? .notAsked
        let isOn = bridge.config.enabledSources.contains(source)
        return HStack(spacing: 10) {
            Image(systemName: source.symbol)
                .phoneFont(16, .medium)
                .foregroundStyle(isOn ? C.add : C.soft)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(source.title)
                        .phoneFont(W.nameSize, .medium)
                        .foregroundStyle(C.text)
                    Text(perm.label)
                        .phoneFont(11, .medium)
                        .foregroundStyle(permColor(perm))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(permColor(perm).opacity(0.15)))
                }
                Text(source.subtitle)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(
                "",
                isOn: Binding(
                    get: { isOn },
                    set: { next in Task { await bridge.setSource(source, enabled: next) } }
                )
            )
            .labelsHidden()
            .tint(C.add)
            .disabled(perm == .unavailable)
            .accessibilityIdentifier("phoneBridge.source.\(source.rawValue)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent Mac Queries")
                .phoneFont(W.detailSize, .semibold)
                .foregroundStyle(C.soft)
            VStack(spacing: 0) {
                ForEach(Array(bridge.recentActivity.prefix(10).enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 { PhoneHairline() }
                    HStack(spacing: 8) {
                        PhoneDot(color: item.ok ? C.add : C.del, size: 7, pulses: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.source).\(item.action)")
                                .phoneFont(W.detailSize, .medium)
                                .foregroundStyle(C.text)
                            Text("\(item.hostName) · \(item.durationMs)ms · \(item.summary)")
                                .phoneFont(11)
                                .foregroundStyle(C.mute)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(C.bg.opacity(0.65)))
        }
    }

    private func permColor(_ state: PhonePermissionState) -> Color {
        switch state {
        case .allowed: C.add
        case .notAsked: C.soft
        case .denied, .restricted: C.del
        case .unavailable: C.mute
        }
    }
}
