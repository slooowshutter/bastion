import AppKit
import BastionKit
import SwiftUI

struct MacTalkPanel: View {
    @ObservedObject var model: DashboardModel
    let room: MacTalkRoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let session = room.session
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Talk").font(.title2.bold())
                Spacer()
                picker
                Button("Done") {
                    room.close()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("talk.done")
            }
            Text("The selected Mac sends audio to your voice providers and saves a transcript. Talking can use credits.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            Divider()
            if !room.ready {
                ContentUnavailableView("Choose a connected Mac", systemImage: "desktopcomputer")
            } else if !room.hasSnapshot {
                ProgressView("Waiting for the selected Mac…")
            } else {
                transcript(session)
                if let message = session.message {
                    Text(verbatim: message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                MacTalkControls(phase: session.phase, reduceMotion: reduceMotion, start: {
                    guard session.phase == .idle else { return }
                    room.start(session, held: false)
                }, stop: session.stopAction)
                .environment(\.notionTokens, model.look.tokens)
                let muted = session.microphoneAction?.mute == false
                if let started = session.startedAt {
                    MacTalkMicrophone(started: started, action: session.microphoneAction, meter: session.meter, perform: session.perform)
                }
                MacTalkHold(enabled: room.ready && !muted, holding: session.holding, focus: room.ready && !muted,
                            press: { room.start(session, held: true) },
                            release: { session.release() }, cancel: { if session.holding { session.close() } })
                    .id(ObjectIdentifier(session))
                Text("With this control focused, hold right Option to speak or interrupt a reply. Release to finish speaking. Conversation mode listens until you mute or stop.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 520, height: 480)
        .background(TalkPanelWindow(room: room))
        .onAppear { room.show(model) }
        .onDisappear { room.close() }
        .onChange(of: model.page) { if model.page != .talks { room.close(); dismiss() } }
        .onChange(of: model.forward) { room.refresh() }
        .onChange(of: model.appGeneration) { room.refresh() }
        .onChange(of: model.needsYou.windowHidden) { room.refresh() }
        .onChange(of: model.owner?.dashboard?.placement) { room.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { room.resign($0.object) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { room.resign($0.object) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { event in
            if let window = event.object as? NSWindow, !window.occlusionState.contains(.visible) { room.resign(window) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in room.session.close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in room.session.close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in room.session.close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in room.session.close() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: MacPresence.screenLocked)) { _ in room.session.close() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("talk.panel")
    }

    private var picker: some View {
        Menu {
            ForEach(room.choices) { choice in
                Button { room.choose(choice.id) } label: {
                    if room.selected == choice.id { Label(choice.name, systemImage: "checkmark") }
                    else { Text(verbatim: choice.name) }
                }
            }
        } label: {
            Label(room.choices.first { $0.id == room.selected }?.name ?? "Select Mac", systemImage: "desktopcomputer")
        }
        .disabled(room.choices.isEmpty || room.session.phase != .idle)
        .accessibilityIdentifier("talk.machine")
    }

    @ViewBuilder private func transcript(_ session: MacTalkSession) -> some View {
        if let receipt = session.receipt {
            VStack(spacing: 12) {
                Label("Saved to Ideas", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                Button("Open the idea") {
                    Task { await room.openIdea(receipt, from: session) }
                }
                .accessibilityIdentifier("talk.openSaved")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if session.lines.isEmpty {
            ContentUnavailableView("Talk on this Mac", systemImage: "waveform",
                description: Text("Your words and the agent’s replies will appear here."))
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(session.lines, id: \.seq) { line in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.who == "agent" ? "Agent" : "You").font(.caption.bold()).foregroundStyle(.secondary)
                                Text(verbatim: line.text).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.seq)
                        }
                    }
                }
                .onChange(of: session.lines.last?.seq, initial: true) { _, seq in
                    if let seq { reader.scrollTo(seq, anchor: .bottom) }
                }
            }
        }
    }
}

private struct TalkPanelWindow: NSViewRepresentable {
    let room: MacTalkRoom

    final class Observer: NSView {
        weak var room: MacTalkRoom?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            room?.attach(window)
        }
    }

    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        view.room = room
        return view
    }

    func updateNSView(_ view: Observer, context: Context) {}
}
