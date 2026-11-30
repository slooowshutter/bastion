import BastionKit
import SwiftUI

// Part 20 (CONTRACTS-8.md 20.4). The Network sheet, from "Network speed" of
// the Machines sheet: for each paired Mac, every device of its tailnet with
// whether Bastion is open there, the path, the ping, and the speed both ways
// measured from the Mac. A tap on a device tests it; "Test all" tests every
// online one, one after the other. The Mac's Settings → Network shows the
// same, in its columns.

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias W = PhoneTheme.Workspaces
private typealias M = PhoneTheme.Machines

/// The lengths of the sheet.
enum NetworkSheetMetrics {
    /// A device's glyph: a step smaller than a Mac's of the Machines sheet.
    static let glyph: CGFloat = 34
    static let glyphIcon: CGFloat = 15
    /// The speeds at the right of a row.
    static let speedSize: CGFloat = 14
    /// A row of a device that is offline.
    static let offlineAlpha = 0.5
}

private typealias S = NetworkSheetMetrics

/// The sheet.
struct NetworkSheet: View {
    var machines: [PhoneMachineRow]
    var network: PhoneNetwork

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            NetworkSheetHead { dismiss() }
            ScrollView {
                NetworkSheetList(machines: machines, network: network, now: Date())
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .task {
            network.shows = true
            network.readAll(machines)
        }
        .onDisappear { network.shows = false }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.network")
    }
}

struct NetworkSheetHead: View {
    var done: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text("Network")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Done", action: done)
                .phoneFont(N.cancelSize, .medium)
                .foregroundStyle(C.soft)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("network.done")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }
}

/// Each Mac with its devices, then how the speed is measured. Its own view, so a picture draws it with no scroll view.
struct NetworkSheetList: View {
    var machines: [PhoneMachineRow]
    var network: PhoneNetwork
    var now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(machines.enumerated()), id: \.element.id) { index, mac in
                NetworkMacPart(mac: mac, entry: network.entry(mac.recordID), first: index == 0, now: now) { action in
                    switch action {
                    case .test(let address): network.test(mac.recordID, address: address)
                    case .testAll: network.testAll(mac.recordID)
                    case .stop: network.stop(mac.recordID)
                    case .read: network.read(mac.recordID)
                    }
                }
            }
            Text("A tap on a device tests it from the Mac: Tailscale's ping, then the speed both ways over the Bastion app. A device where Bastion is closed gets the ping only. A test sends more the faster the link, up to a few hundred MB each way.")
                .phoneFont(W.detailSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.top, W.groupTop)
        }
    }
}

private enum NetworkAction {
    case test(String), testAll, stop, read
}

/// One Mac: "From charlot" with "Test all", then its devices.
private struct NetworkMacPart: View {
    var mac: PhoneMachineRow
    var entry: TailnetSpeed
    var first: Bool
    var now: Date
    var act: @MainActor (NetworkAction) -> Void

    var body: some View {
        let connected = mac.link == .connected
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("From \(mac.machine.name)")
                    .phoneFont(W.groupSize, .medium)
                    .foregroundStyle(C.mute)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: N.gap)
                if entry.isTesting {
                    NetworkPill(title: "Stop", on: !entry.queue.isEmpty) { act(.stop) }
                } else {
                    NetworkPill(title: "Test all", on: connected && entry.tailnet?.devices.contains(where: \.online) == true) { act(.testAll) }
                        .accessibilityIdentifier("network.testAll.\(mac.recordID)")
                }
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, first ? W.groupTopFirst : W.groupTop)
            .padding(.bottom, W.groupBottom)

            if !connected {
                NetworkLine(text: "\(mac.machine.name) is not connected.", color: C.mute)
            } else if let error = entry.error, entry.tailnet == nil {
                NetworkLine(text: "The tailnet of \(mac.machine.name) was not read: \(error)", color: C.del)
                NetworkPill(title: "Try again", on: !entry.reading) { act(.read) }
                    .padding(.horizontal, PhoneTheme.Metric.side)
            } else if let tailnet = entry.tailnet {
                ForEach(tailnet.devices, id: \.address) { device in
                    NetworkDeviceRow(
                        device: device, testing: entry.testing == device.address, waiting: entry.queue.contains(device.address),
                        failure: entry.failures[device.address], now: now
                    ) { act(.test(device.address)) }
                    .accessibilityIdentifier("network.device.\(mac.recordID).\(device.address)")
                }
            } else {
                HStack(spacing: N.gap) {
                    ProgressView().tint(C.mute)
                    Text("Reading the tailnet of \(mac.machine.name)…").phoneFont(W.detailSize).foregroundStyle(C.mute)
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.vertical, W.rowVertical)
            }
        }
    }
}

private struct NetworkLine: View {
    var text: String
    var color: Color

    var body: some View {
        Text(verbatim: text)
            .phoneFont(W.detailSize)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.vertical, W.rowVertical)
    }
}

/// One device: its glyph, its name, whether Bastion is open, the path and the ping; the speeds at the right. A
/// tap tests it.
private struct NetworkDeviceRow: View {
    var device: BNTailnetDevice
    var testing: Bool
    var waiting: Bool
    var failure: String?
    var now: Date
    var test: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        let last = device.hasLast ? device.last : nil
        Button(action: test) {
            HStack(alignment: .center, spacing: M.glyphGap) {
                RoundedRectangle(cornerRadius: M.glyphRadius * factor, style: .continuous)
                    .fill(C.soft.opacity(M.glyphWash))
                    .frame(width: S.glyph * factor, height: S.glyph * factor)
                    .overlay {
                        Image(systemName: symbol)
                            .phoneFont(S.glyphIcon, .medium)
                            .foregroundStyle(C.soft)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: W.rowLineGap) {
                    Text(verbatim: device.name)
                        .phoneFont(W.nameSize, .medium)
                        .foregroundStyle(C.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: W.machineGap) {
                        PhoneDot(color: open ? C.add : C.mute, size: W.machineDot, pulses: false)
                        Text(detail(last))
                            .foregroundStyle(C.mute)
                            .lineLimit(1)
                    }
                    .phoneFont(W.detailSize)
                    if let note = failure ?? TailnetWords.note(device) {
                        Text(verbatim: note)
                            .phoneFont(W.detailSize)
                            .foregroundStyle(failure != nil ? C.del : C.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: N.gap)
                speeds(last)
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.vertical, W.rowVertical)
            .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!device.online || testing || waiting)
        .opacity(device.online ? 1 : S.offlineAlpha)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(last))
        .accessibilityHint(device.online ? "Tests the link from the Mac" : "")
    }

    private var open: Bool { device.online && !device.apps.isEmpty }

    private var symbol: String {
        switch TailnetWords.kind(os: device.os) {
        case .phone: "iphone"
        case .computer: "desktopcomputer"
        case .server: "server.rack"
        case .other: "display"
        }
    }

    /// "Open · Relay · par · 21 ms", "Closed · Direct", "Offline".
    private func detail(_ last: BNLinkTest?) -> String {
        guard device.online else { return "Offline" }
        let path = TailnetWords.shownPath(device)
        return [TailnetWords.app(device), TailnetWords.path(path.path, relay: path.relay), last.flatMap { TailnetWords.ping($0.pingMs) }]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// The speeds one over the other, or what the test does now.
    @ViewBuilder
    private func speeds(_ last: BNLinkTest?) -> some View {
        if testing {
            ProgressView().tint(C.soft)
        } else if waiting {
            Text("Waiting").phoneFont(W.detailSize).foregroundStyle(C.mute)
        } else if let last, last.downBps > 0 || last.upBps > 0 {
            VStack(alignment: .trailing, spacing: W.rowLineGap) {
                Text("↓ \(TailnetWords.speed(last.downBps) ?? "—")")
                Text("↑ \(TailnetWords.speed(last.upBps) ?? "—")")
            }
            .phoneFont(S.speedSize, .medium)
            .monospacedDigit()
            .foregroundStyle(C.text)
            .lineLimit(1)
        } else if device.online {
            Text("Test")
                .phoneFont(W.detailSize, .medium)
                .foregroundStyle(C.soft)
        }
    }

    private func spoken(_ last: BNLinkTest?) -> String {
        var parts = [device.name, detail(last)]
        if testing { parts.append("testing") }
        if waiting { parts.append("waiting") }
        if let last {
            if let down = TailnetWords.speed(last.downBps) { parts.append("download \(down)") }
            if let up = TailnetWords.speed(last.upBps) { parts.append("upload \(up)") }
            if last.testedMs > 0 { parts.append(TailnetWords.tested(last.testedMs, now: now)) }
        }
        if let note = failure ?? TailnetWords.note(device) { parts.append(note) }
        return parts.joined(separator: ", ")
    }
}

/// A small pill button: "Test all", "Stop", "Try again".
private struct NetworkPill: View {
    var title: String
    var on: Bool
    var tap: @MainActor () -> Void

    var body: some View {
        Button(action: tap) {
            Text(title)
                .phoneFont(W.pillSize, .semibold)
                .foregroundStyle(on ? C.text : C.mute)
                .lineLimit(1)
                .padding(.horizontal, PhoneTheme.Approval.inside)
                .phoneMinHeight(W.pillHeight, text: W.pillSize)
                .background(Capsule().fill(C.text.opacity(on ? 0.12 : 0.05)))
                .tapTarget(height: W.pillHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!on)
    }
}

/// "Network speed" at the bottom of the Machines sheet: opens the Network sheet.
struct NetworkEntryRow: View {
    var tap: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        Button(action: tap) {
            HStack(spacing: M.glyphGap) {
                RoundedRectangle(cornerRadius: M.glyphRadius * factor, style: .continuous)
                    .fill(C.blue.opacity(M.glyphWash))
                    .frame(width: M.glyph * factor, height: M.glyph * factor)
                    .overlay {
                        Image(systemName: "wifi").phoneFont(M.glyphIcon, .medium).foregroundStyle(C.blue)
                    }
                VStack(alignment: .leading, spacing: W.rowLineGap) {
                    Text("Network speed").phoneFont(W.nameSize, .medium).foregroundStyle(C.text)
                    Text("Ping and speed of each device").phoneFont(W.detailSize).foregroundStyle(C.mute)
                }
                Spacer(minLength: N.gap)
                Image(systemName: "chevron.right").phoneFont(W.detailSize, .semibold).foregroundStyle(C.faint)
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.vertical, W.rowVertical)
            .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("machines.network")
    }
}

extension PhoneSample {
    /// The Network sheet of the pictures: charlot's tailnet of `kind`.
    @MainActor static func network(_ kind: TailnetSample.Case, now: Date) -> PhoneNetwork {
        PhoneNetwork.sample([charlot.recordID: TailnetSample.speed(kind, now: now)])
    }
}
