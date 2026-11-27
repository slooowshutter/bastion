import AppKit
import PitwallKit
import SwiftUI

// Part 20 (CONTRACTS-8.md 20.4). The Network page: for each server Mac, every
// device of its tailnet, with the path Tailscale takes to it, the ping, and
// the speed both ways measured from the server over the device's own Bastion
// connection. "Test" tests one device, "Test all" every online one, one after
// the other. A device with no Bastion app open gets the ping only.

extension SettingsPage {
    static let network = SettingsPage(
        id: .network, label: "Network", glyph: .wifi, category: "Network",
        rows: { _ in NetworkPageRows.rows },
        view: { model in
            AnyView(
                SettingsPane(model: model, title: "Network", note: NetworkPageRows.note) {
                    NetworkContent(model: model, found: nil)
                })
        },
        results: { model, found in AnyView(NetworkContent(model: model, found: Set(found.map(\.id)))) })
}

/// The rows of the page for the window's search and the command bar ("Network: Test the speed").
enum NetworkPageRows {
    static let test = "network.test"
    static let note = "The speed between each server Mac and the devices of its tailnet."
    static let rows = [
        SettingsPage.Row(
            id: test, label: "Test the speed", description: "Download, upload and ping from the server to each device",
            keywords: "speed test tailscale bandwidth ping latency upload download network wifi relay direct derp iphone")
    ]
}

/// The lengths of the page.
enum NetworkMetrics {
    /// The columns at the right of a row, each with its words lined up at its right.
    static let appWidth: CGFloat = 64
    static let pathWidth: CGFloat = 92
    static let pingWidth: CGFloat = 46
    static let speedWidth: CGFloat = 80
    static let actionWidth: CGFloat = 56
    static let columnSpacing: CGFloat = 10
    /// The words over the columns: 11.5 in `mute`.
    static let columnFont: CGFloat = 11.5
    static let valueFont: CGFloat = 12.5
    /// The host's heading, over its devices.
    static let hostTop: CGFloat = 8
    static let hostBottom: CGFloat = 6
    /// A row's note: a step under its second line.
    static let noteTop: CGFloat = 2
    /// A row of a device that is offline.
    static let offlineAlpha = 0.55
    /// The small button of a row: the web's `Button` at 26 high.
    static let smallButtonHeight: CGFloat = 26
    static let footTop: CGFloat = 18
    /// How often the page's "Tested … ago" is said again, in seconds.
    static let clockStep: TimeInterval = 30
    /// A row of one line: its glyph in a square of 28, the glyph 15.
    static let glyphBox: CGFloat = 28
    static let glyph: CGFloat = 15
    static let glyphRadius: CGFloat = 8
    static let rowPadding: CGFloat = 9
}

/// The page's names of its parts, for the window's tests and VoiceOver.
enum NetworkIDs {
    static func host(_ hostID: String) -> String { "network.host.\(hostID)" }
    static func device(_ hostID: String, _ address: String) -> String { "network.device.\(hostID).\(address)" }
    static func test(_ hostID: String, _ address: String) -> String { "network.testOne.\(hostID).\(address)" }
    static func testAll(_ hostID: String) -> String { "network.testAll.\(hostID)" }
}

/// The page with an app: one part for each server Mac. With `found`, as the results of a search show it.
private struct NetworkContent: View {
    @ObservedObject var model: SettingsModel
    let found: Set<String>?

    var body: some View {
        if let app = model.app {
            NetworkHosts(model: model, machines: MachinesFeed.of(app), feed: NetworkFeed.of(app))
                .settingsRow(NetworkPageRows.test, model: model, outset: false)
        } else {
            NetworkEmpty(tokens: model.tokens)
        }
    }
}

private struct NetworkHosts: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var machines: MachinesFeed
    @ObservedObject var feed: NetworkFeed

    var body: some View {
        let servers = machines.facts.filter { !$0.isLocal }
        VStack(alignment: .leading, spacing: 0) {
            if servers.isEmpty { NetworkEmpty(tokens: model.tokens) }
            // "Tested 4 min ago" moves on while the page shows.
            TimelineView(.periodic(from: .now, by: NetworkMetrics.clockStep)) { context in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(servers, id: \.id) { host in
                        NetworkHostPart(
                            feed: feed, hostID: host.id, name: host.name, isReady: host.connection == .ready, tokens: model.tokens,
                            now: context.date)
                    }
                }
            }
            if !servers.isEmpty { NetworkFoot(tokens: model.tokens) }
        }
        .onAppear {
            machines.watch(true)
            feed.watch(true)
        }
        .onDisappear {
            machines.watch(false)
            feed.watch(false)
        }
    }
}

/// With no server Mac.
private struct NetworkEmpty: View {
    let tokens: StyleTokens

    var body: some View {
        Text("No server Mac yet. The speed is measured from a Mac that runs Bastion for your other devices, over Tailscale.")
            .foregroundStyle(Color(tokens.soft))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
            .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// One server Mac: its heading with "Test all", the words over the columns, and a row for each device.
struct NetworkHostPart: View {
    @ObservedObject var feed: NetworkFeed
    let hostID: String
    let name: String
    let isReady: Bool
    let tokens: StyleTokens
    let now: Date

    var body: some View {
        let state = feed.state(hostID)
        let mute = MachinesMetrics.mute(tokens)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: SettingsMetrics.buttonSpacing) {
                Text("From \(name)")
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .text(tokens, SettingsMetrics.headingFont, .medium)
                if let tailnet = state.tailnet {
                    let online = tailnet.devices.filter(\.online).count
                    Text("\(online) of \(tailnet.devices.count) devices online")
                        .foregroundStyle(mute)
                        .lineLimit(1)
                        .text(tokens, MachinesMetrics.detailFont)
                }
                Spacer(minLength: 0)
                if state.isTesting {
                    NetworkButton(tokens: tokens, title: "Stop", on: !state.queue.isEmpty) { feed.stop(hostID) }
                        .help(state.queue.isEmpty ? "The last test ends on its own" : "Drop the tests that wait")
                } else {
                    NetworkButton(tokens: tokens, title: "Test all", on: isReady && state.tailnet?.devices.contains(where: \.online) == true) {
                        feed.testAll(hostID)
                    }
                    .help("Test every online device, one after the other")
                    .accessibilityIdentifier(NetworkIDs.testAll(hostID))
                }
            }
            .padding(.top, NetworkMetrics.hostTop)
            .padding(.bottom, NetworkMetrics.hostBottom)
            .accessibilityIdentifier(NetworkIDs.host(hostID))

            if !isReady {
                NetworkLine(text: "\(name) is not connected.", color: Color(tokens.soft), tokens: tokens)
            } else if let error = state.error, state.tailnet == nil {
                HStack(spacing: SettingsMetrics.buttonSpacing) {
                    NetworkLine(text: "The tailnet of \(name) was not read: \(error)", color: AgentsMetrics.red(tokens), tokens: tokens)
                    NetworkButton(tokens: tokens, title: "Try again", on: !state.reading) { feed.read(hostID) }
                }
            } else if let tailnet = state.tailnet {
                NetworkColumns(hostName: name, tokens: tokens)
                if tailnet.devices.isEmpty {
                    NetworkLine(text: "No other device is in the tailnet of \(name).", color: Color(tokens.soft), tokens: tokens)
                }
                ForEach(tailnet.devices, id: \.address) { device in
                    NetworkDeviceRow(
                        device: device, hostID: hostID, hostName: name, testing: state.testing == device.address, waiting: state.queue.contains(device.address),
                        failure: state.failures[device.address], canTest: isReady, tokens: tokens, now: now
                    ) {
                        feed.test(hostID, address: device.address)
                    }
                    .accessibilityIdentifier(NetworkIDs.device(hostID, device.address))
                    Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
                }
            } else {
                HStack(spacing: SettingsMetrics.buttonSpacing) {
                    ProgressView().controlSize(.small)
                    NetworkLine(text: "Reading the tailnet of \(name)…", color: Color(tokens.soft), tokens: tokens)
                }
            }
        }
        .padding(.bottom, SettingsMetrics.rowSpacing)
    }
}

/// A line of words in a part.
private struct NetworkLine: View {
    let text: String
    let color: Color
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, MachinesMetrics.detailFont, leading: MachinesMetrics.detailLeading)
            .padding(.vertical, SettingsMetrics.rowPadding / 2)
    }
}

/// The words over the columns, lined up with the rows' values.
private struct NetworkColumns: View {
    let hostName: String
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: NetworkMetrics.columnSpacing) {
            Text("Device").frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, NetworkMetrics.glyphBox + MachinesMetrics.rowSpacing)
            Text("Bastion").frame(width: NetworkMetrics.appWidth, alignment: .leading)
                .help("Whether the Bastion app is open on the device: the speed needs it")
            Text("Path").frame(width: NetworkMetrics.pathWidth, alignment: .leading)
                .help("How Tailscale carries the packets between \(hostName) and the device")
            Text("Ping").frame(width: NetworkMetrics.pingWidth, alignment: .trailing)
                .help("The round trip of Tailscale's ping, on the path it found")
            Text("Download").frame(width: NetworkMetrics.speedWidth, alignment: .trailing)
                .help("From \(hostName) to the device")
            Text("Upload").frame(width: NetworkMetrics.speedWidth, alignment: .trailing)
                .help("From the device to \(hostName)")
            Color.clear.frame(width: NetworkMetrics.actionWidth, height: 1)
        }
        .foregroundStyle(MachinesMetrics.mute(tokens))
        .lineLimit(1)
        .text(tokens, NetworkMetrics.columnFont, .medium)
        .padding(.bottom, NetworkMetrics.noteTop)
    }
}

/// One device: its glyph, its name and what runs there, its path, ping and speeds, and its "Test".
struct NetworkDeviceRow: View {
    let device: PWTailnetDevice
    let hostID: String
    let hostName: String
    let testing: Bool
    let waiting: Bool
    let failure: String?
    let canTest: Bool
    let tokens: StyleTokens
    let now: Date
    let test: () -> Void

    var body: some View {
        let last = device.hasLast ? device.last : nil
        let path = TailnetWords.shownPath(device)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: NetworkMetrics.columnSpacing) {
                HStack(spacing: MachinesMetrics.rowSpacing) {
                    TailnetWords.kind(os: device.os).glyph.view(size: NetworkMetrics.glyph, color: Color(tokens.soft))
                        .frame(width: NetworkMetrics.glyphBox, height: NetworkMetrics.glyphBox)
                        .background(RoundedRectangle(cornerRadius: NetworkMetrics.glyphRadius).fill(tokens.pressShade))
                        .accessibilityHidden(true)
                    Text(device.name)
                        .foregroundStyle(Color(tokens.text))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The system, the apps and the time of the last test: under the pointer, not on the row.
                .help(about(last))
                NetworkAppMark(device: device, tokens: tokens)
                    .frame(width: NetworkMetrics.appWidth, alignment: .leading)
                NetworkPathChip(path: path.path, relay: path.relay, online: device.online, tokens: tokens)
                    .frame(width: NetworkMetrics.pathWidth, alignment: .leading)
                value(last.flatMap { TailnetWords.ping($0.pingMs) }, help: pingHelp(last))
                    .frame(width: NetworkMetrics.pingWidth, alignment: .trailing)
                value(last.flatMap { TailnetWords.speed($0.downBps) }, help: "From \(hostName) to \(device.name)")
                    .frame(width: NetworkMetrics.speedWidth, alignment: .trailing)
                value(last.flatMap { TailnetWords.speed($0.upBps) }, help: "From \(device.name) to \(hostName)")
                    .frame(width: NetworkMetrics.speedWidth, alignment: .trailing)
                action
                    .frame(width: NetworkMetrics.actionWidth, height: NetworkMetrics.smallButtonHeight, alignment: .trailing)
            }
            // Only a problem gets a line of its own.
            if let note = failure ?? TailnetWords.note(device) {
                Text(note)
                    .foregroundStyle(failure != nil ? AgentsMetrics.red(tokens) : AgentsMetrics.amber(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, MachinesMetrics.detailFont, leading: MachinesMetrics.detailLeading)
                    .padding(.top, NetworkMetrics.noteTop)
                    .padding(.leading, NetworkMetrics.glyphBox + MachinesMetrics.rowSpacing)
            }
        }
        .padding(.vertical, NetworkMetrics.rowPadding)
        .opacity(device.online ? 1 : NetworkMetrics.offlineAlpha)
        .accessibilityElement(children: .contain)
    }

    /// "iOS · Marc's iPhone · Tested 4 min ago".
    private func about(_ last: PWLinkTest?) -> String {
        var parts = [device.os] + device.apps
        if let last, last.testedMs > 0 { parts.append(TailnetWords.tested(last.testedMs, now: now)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func pingHelp(_ last: PWLinkTest?) -> String {
        guard let last, last.pingMs > 0 else { return "No ping yet" }
        let app = last.appRttMs > 0 ? "; Bastion's own round trip \(last.appRttMs) ms" : ""
        return "Tailscale's ping \(last.pingMs) ms\(app)"
    }

    private func value(_ text: String?, help: String) -> some View {
        Text(text ?? "—")
            .foregroundStyle(text == nil ? MachinesMetrics.mute(tokens) : Color(tokens.text))
            .monospacedDigit()
            .lineLimit(1)
            .opacity(testing ? SettingsMetrics.offAlpha : 1)
            .text(tokens, NetworkMetrics.valueFont)
            .help(help)
    }

    @ViewBuilder
    private var action: some View {
        if testing {
            ProgressView()
                .controlSize(.small)
                .help("Testing")
                .accessibilityLabel("Testing \(device.name)")
        } else if !device.online {
            // Nothing to test: no button, and its column keeps its room (a modified `EmptyView` takes none).
            Color.clear
        } else if waiting {
            Text("Waiting").foregroundStyle(MachinesMetrics.mute(tokens)).lineLimit(1).text(tokens, NetworkMetrics.valueFont)
        } else {
            NetworkButton(tokens: tokens, title: "Test", on: canTest, small: true, action: test)
                .help(device.testable ? "Ping \(device.name), then measure both ways" : "Ping \(device.name): open Bastion there to measure the speed")
                .accessibilityLabel("Test \(device.name)")
                .accessibilityIdentifier(NetworkIDs.test(hostID, device.address))
        }
    }
}

/// "Open" with a green dot when the Bastion app runs on the device, "Closed" with a hollow one, or "Offline".
private struct NetworkAppMark: View {
    let device: PWTailnetDevice
    let tokens: StyleTokens

    var body: some View {
        let open = device.online && !device.apps.isEmpty
        HStack(spacing: MachinesMetrics.stateSpacing) {
            Circle()
                .strokeBorder(open ? .clear : MachinesMetrics.mute(tokens), lineWidth: 1)
                .background(Circle().fill(open ? Color(MachinesHealthMetrics.green) : .clear))
                .frame(width: MachinesMetrics.stateDot, height: MachinesMetrics.stateDot)
            Text(TailnetWords.app(device))
                .foregroundStyle(open ? Color(tokens.soft) : MachinesMetrics.mute(tokens))
                .lineLimit(1)
                .text(tokens, NetworkMetrics.valueFont)
        }
        .help(open ? "Bastion is open: \(device.apps.joined(separator: ", "))" : device.online ? "Bastion is not open: the ping only" : "The device is offline")
        .accessibilityElement(children: .combine)
    }
}

/// "Direct" with a green dot, "Relay · par" with an amber one, or "—".
private struct NetworkPathChip: View {
    let path: PWLinkPath
    let relay: String
    let online: Bool
    let tokens: StyleTokens

    var body: some View {
        let words = online ? TailnetWords.path(path, relay: relay) : nil
        HStack(spacing: MachinesMetrics.stateSpacing) {
            Circle()
                .fill(dot)
                .frame(width: MachinesMetrics.stateDot, height: MachinesMetrics.stateDot)
            Text(words ?? "—")
                .foregroundStyle(words == nil ? MachinesMetrics.mute(tokens) : Color(tokens.soft))
                .lineLimit(1)
                .text(tokens, NetworkMetrics.valueFont)
        }
        .help(online ? TailnetWords.pathHelp(path, relay: relay) : "The device is offline")
        .accessibilityElement(children: .combine)
    }

    private var dot: Color {
        guard online else { return MachinesMetrics.mute(tokens).opacity(SettingsMetrics.offAlpha) }
        switch path {
        case .direct: return Color(MachinesHealthMetrics.green)
        case .relay: return Color(AgentsMetrics.amber)
        default: return MachinesMetrics.mute(tokens)
        }
    }
}

/// How the speed is measured, under the hosts.
struct NetworkFoot: View {
    let tokens: StyleTokens

    var body: some View {
        Text(
            "The server measures both ways over the Bastion app's own connection, so a device needs Bastion open; any other device gets Tailscale's ping only. A test sends more the faster the link, up to a few hundred MB each way: on a phone's cellular plan it uses data."
        )
        .foregroundStyle(MachinesMetrics.mute(tokens))
        .fixedSize(horizontal: false, vertical: true)
        .text(tokens, MachinesMetrics.detailFont, leading: MachinesMetrics.detailLeading)
        .padding(.top, NetworkMetrics.footTop - SettingsMetrics.rowSpacing)
    }
}

/// The web's `Button`: white at 0.08, at 0.12 under the pointer; `small` for a row.
private struct NetworkButton: View {
    let tokens: StyleTokens
    let title: String
    let on: Bool
    var small = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(tokens.ui(small ? NetworkMetrics.valueFont : MachinesMetrics.buttonFont))
                .foregroundStyle(Color(tokens.text))
                .lineLimit(1)
                .padding(.horizontal, SettingsMetrics.buttonPadding)
                .frame(height: small ? NetworkMetrics.smallButtonHeight : SettingsMetrics.buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: SettingsMetrics.buttonRadius)
                        .fill(Color(SettingsMetrics.white, alpha: hovered && on ? MachinesMetrics.buttonHoverAlpha : MachinesMetrics.buttonAlpha)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .opacity(on ? 1 : SettingsMetrics.offAlpha)
        .onHover { hovered = $0 }
    }
}

/// The glyph of a device of the tailnet, Lucide's: `Smartphone`, `Monitor`, `Server`, or `MonitorSmartphone`.
enum NetworkGlyph: Equatable, Sendable {
    case phone, computer, server, machine

    func view(size: CGFloat, color: Color) -> some View {
        Outline(glyph: self)
            .stroke(color, style: StrokeStyle(lineWidth: DockMetrics.iconStroke * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }

    private struct Outline: Shape {
        let glyph: NetworkGlyph

        func path(in rect: CGRect) -> Path {
            switch glyph {
            case .computer: return MachineGlyph.desktop.path(in: rect)
            case .machine: return MachineGlyph.machine.path(in: rect)
            case .phone:
                var pen = SettingsPen(rect: rect)
                pen.rect(5, 2, 14, 20, radius: 2)
                pen.move(12, 18)
                pen.line(12.01, 18)
                return pen.path
            case .server:
                var pen = SettingsPen(rect: rect)
                pen.rect(2, 2, 20, 8, radius: 2)
                pen.rect(2, 14, 20, 8, radius: 2)
                for y: CGFloat in [6, 18] {
                    pen.move(6, y)
                    pen.line(6.01, y)
                }
                return pen.path
            }
        }
    }
}
