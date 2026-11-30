import AppKit
import PitwallKit
import SwiftUI
import os

// Part 21 (CONTRACTS-8.md 21.3). "What Bastion can reach", from the button at
// the bottom of Files and logs: for the host the page shows, the list of
// `read_access` (the macOS permissions, what launchd starts, the folders),
// read each time the sheet opens and on Refresh, and kept nowhere. The words
// are the engine's; the app draws them. "Open System Settings", "Show in
// Finder" act on this Mac, so only for this Mac's Local engine.

private let accessLogger = Logger(subsystem: "pitwall", category: "settings.access")

/// The lengths of the sheet, beside the Settings window's own.
enum AccessMetrics {
    static let width: CGFloat = 640
    static let height: CGFloat = 620
    static let rowPadding: CGFloat = 9
    static let pathFont: CGFloat = 11.5
    static let stateWidth: CGFloat = 116
    static let headerGap: CGFloat = 3
}

/// The list of one host, read when asked.
@MainActor
final class AccessReading: ObservableObject {
    enum Phase: Equatable {
        case reading
        case failed(String)
        /// The host's engine is older than `read_access`.
        case outdated
        case shown(PWAccess)
    }

    @Published private(set) var phase = Phase.reading
    /// A Refresh on its way: the list shown stays until the answer.
    @Published private(set) var busy = false
    let host: FilesHost
    private let send: FilesSource.Send
    /// Only the answer of the newest read is shown.
    private var asked = 0

    init(host: FilesHost, send: @escaping FilesSource.Send) {
        self.host = host
        self.send = send
    }

    func read() {
        asked += 1
        let number = asked
        busy = true
        if case .shown = phase {} else { phase = .reading }
        send(host.id, .readAccess(PWReadAccess())) { [weak self] answer in
            guard let self, number == self.asked else { return }
            self.busy = false
            switch answer {
            case .success(.access(let access)):
                self.phase = .shown(access)
            case .success:
                self.phase = .failed(DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                // The host's reason can hold a path: private.
                accessLogger.error("read_access failed on \(self.host.id, privacy: .private): \(failure.text, privacy: .private)")
                self.phase = FilesPageFacts.isOutdated(failure.text) ? .outdated : .failed(failure.text)
            }
        }
    }
}

/// The sheet over the Settings window.
struct AccessSheet: View {
    @StateObject var reading: AccessReading
    let tokens: StyleTokens
    /// A picture can be taller, to show the whole list.
    var height = AccessMetrics.height
    let done: () -> Void

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        let name = reading.host.name
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: SettingsMetrics.rowSpacing) {
                VStack(alignment: .leading, spacing: AccessMetrics.headerGap) {
                    Text("What Bastion can reach on \(name)").foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.titleFont, .medium)
                    Text("Read from \(name) now, and kept nowhere.").foregroundStyle(mute).text(tokens, SettingsMetrics.descriptionFont)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if reading.busy {
                    ProgressView().controlSize(.small)
                }
                AgentsButton(title: "Refresh", small: true, isEnabled: !reading.busy, tokens: tokens) { reading.read() }
                    .help("Read it from \(name) again")
            }
            .padding(SettingsMetrics.confirmPadding)
            Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
            ScrollView {
                AccessContent(reading: reading, tokens: tokens)
                    .padding(.horizontal, SettingsMetrics.confirmPadding)
                    .padding(.bottom, SettingsMetrics.confirmPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
            HStack {
                Spacer(minLength: 0)
                AgentsButton(title: "Done", kind: .main, tokens: tokens, action: done)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(SettingsMetrics.confirmPadding)
        }
        .frame(width: AccessMetrics.width, height: height)
        .background(Color(tokens.sheet))
        .environment(\.colorScheme, .dark)
        .onAppear { reading.read() }
        .onExitCommand(perform: done)
    }
}

private struct AccessContent: View {
    @ObservedObject var reading: AccessReading
    let tokens: StyleTokens

    var body: some View {
        let name = reading.host.name
        switch reading.phase {
        case .reading:
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                ProgressView().controlSize(.small)
                Text("Reading what Bastion can reach on \(name)…").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.descriptionFont)
            }
            .padding(.top, SettingsMetrics.headingTop)
        case .outdated:
            Text("Update Bastion on \(name) to see this.").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.descriptionFont)
                .padding(.top, SettingsMetrics.headingTop)
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 0) {
                AgentsErrorLine(text: "\(name) could not say what Bastion can reach: \(PairSheetModel.shown(reason))", tokens: tokens)
                AgentsButton(title: "Try again", small: true, tokens: tokens) { reading.read() }
                    .padding(.top, AgentsMetrics.rowButtonsTop)
            }
            .padding(.top, SettingsMetrics.headingTop)
        case .shown(let access):
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(access.groups.enumerated()), id: \.offset) { _, group in
                    AccessGroupView(group: group, isLocal: reading.host.isLocal, tokens: tokens)
                }
            }
        }
    }
}

private struct AccessGroupView: View {
    let group: PWAccessGroup
    let isLocal: Bool
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(title: group.title, tokens: tokens) {
                // The page opens on this Mac: for another host, the note says where to go.
                if isLocal, let url = URL(string: group.settingsURL), !group.settingsURL.isEmpty {
                    AgentsButton(title: "Open System Settings", small: true, tokens: tokens) { NSWorkspace.shared.open(url) }
                }
            }
            Text(group.note)
                .foregroundStyle(AgentsMetrics.mute(tokens))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
                .padding(.bottom, AgentsMetrics.rowButtonsTop)
            ForEach(group.rows, id: \.key) { row in
                AccessRowView(row: row, isLocal: isLocal, tokens: tokens)
            }
        }
    }
}

/// One permission, job or folder: its name, what it means and its path at the left; its state, and since when, at
/// the right; Show in Finder and Copy path in its menu.
private struct AccessRowView: View {
    let row: PWAccessRow
    let isLocal: Bool
    let tokens: StyleTokens

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        HStack(alignment: .top, spacing: FilesMetrics.columnSpacing) {
            VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                Text(row.title).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(row.detail).foregroundStyle(mute).fixedSize(horizontal: false, vertical: true).text(tokens, SettingsMetrics.descriptionFont)
                if !row.path.isEmpty {
                    Text(row.path)
                        .font(.system(size: AccessMetrics.pathFont, design: .monospaced))
                        .foregroundStyle(Color(tokens.soft))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(row.path)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !row.state.isEmpty {
                VStack(alignment: .trailing, spacing: SettingsMetrics.descriptionGap) {
                    HStack(spacing: MachinesMetrics.stateSpacing) {
                        Circle()
                            .strokeBorder(row.on ? .clear : mute, lineWidth: 1)
                            .background(Circle().fill(row.on ? Color(MachinesHealthMetrics.green) : .clear))
                            .frame(width: MachinesMetrics.stateDot, height: MachinesMetrics.stateDot)
                        Text(row.state).foregroundStyle(row.on ? Color(tokens.text) : mute).lineLimit(1).text(tokens, SettingsMetrics.descriptionFont)
                    }
                    if row.changedMs > 0 {
                        Text("Since \(Self.day(row.changedMs))").foregroundStyle(mute).lineLimit(1).text(tokens, SettingsMetrics.noteFont)
                    }
                }
                .frame(width: AccessMetrics.stateWidth, alignment: .trailing)
                .accessibilityElement(children: .combine)
            }
            if !row.path.isEmpty {
                AgentsMoreMenu(label: "Actions for \(row.title)", tokens: tokens) {
                    if isLocal {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)]) }
                    }
                    Button("Copy path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(row.path, forType: .string)
                    }
                }
                .padding(.trailing, -AgentsMetrics.moreTuck)
            }
        }
        .padding(.vertical, AccessMetrics.rowPadding)
        .overlay(alignment: .top) { Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line) }
        .accessibilityElement(children: .contain)
    }

    /// "27 Nov 2026".
    static func day(_ ms: UInt64) -> String {
        Date(timeIntervalSince1970: TimeInterval(ms) / 1000).formatted(.dateTime.day().month(.abbreviated).year())
    }
}
