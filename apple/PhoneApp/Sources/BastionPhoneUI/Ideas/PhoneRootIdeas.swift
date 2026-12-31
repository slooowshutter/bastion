import BastionKit
import Observation
import SwiftUI

// Card A1001. What the root builds for the Ideas tab: its parts at the
// launch, its values from the store and the talk, and its actions. Card
// A1101: the talks, the voice settings, and a Talk that waits for its host.
// Card A1501 (CONTRACTS-15.md 4.5, 4.7): the shared inbox at the start, the
// host records for the share extension, and the photos of the rows. Card
// A1803 (CONTRACTS-18.md 7): the posts of X, Build it and Asks of that host.

extension PhoneRoot {
    /// An idea that is in no list any more.
    static let ideaGone = "This idea is not on this phone any more. Pull the list of ideas to refresh it."

    /// The store of the ideas, on `ideas-pending.json` of `folder` and the
    /// first record of `model`, and the talk on it with the voice settings
    /// of that host. Each time the connection of that record becomes ready,
    /// the pending file goes out, the lists are asked again and the
    /// settings are read (CONTRACTS-11.md 7.5). Card A1501: the store
    /// takes what the share extension left before anything else (4.7), and
    /// each change of the host records is copied for the extension
    /// (`SharedHosts`), in the shared folder of `shared` (the App Group).
    /// Card A1803: `xFetch` reads X's addresses (the fixture's own pictures).
    static func ideasParts(
        model: PhoneModel, folder: PhoneFolder, shared: SharedFolder? = SharedFolder.standard(),
        buildDefaults: UserDefaults = .standard,
        xFetch: @escaping @Sendable (URL) async throws -> Data = XStore.download
    ) -> (IdeasStore, VoiceTalk) {
        if let shared {
            do {
                try folder.recoverHosts(from: shared.hosts, keys: model.keys)
            } catch {
                ideasLog.error("Could not recover the paired Macs: \(String(describing: error), privacy: .private)")
            }
        }
        #if targetEnvironment(simulator)
        var host = IdeasHost.firstRecord(of: model)
        if FixtureTalkControls.enabled { host.talk = { _ in FixtureTalkControls.link() } }
        #else
        let host = IdeasHost.firstRecord(of: model)
        #endif
        let x = XStore(host: host, fetch: xFetch, defaults: buildDefaults)
        x.selectHost(model.hosts.first?.id)
        let ideas = IdeasStore(file: PendingIdeasFile(folder: folder), host: host, inbox: shared?.inbox, x: x)
        ideas.takeShared()
        #if targetEnvironment(simulator)
        let talk = FixtureTalkControls.enabled
            ? VoiceTalk(store: ideas, permission: { true }, makeSound: { FixtureTalkControls() })
            : VoiceTalk(store: ideas)
        #else
        let talk = VoiceTalk(store: ideas)
        #endif
        model.recordsChanged = { [weak x, weak talk, hosts = shared?.hosts] records in
            x?.selectHost(records.first?.id)
            talk?.ownerChanged()
            talk?.settings.ownerChanged(records.first)
            do {
                // A missing file or a locked phone must never erase the only surviving copy.
                if !records.isEmpty || FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("hosts.json").path) {
                    try hosts?.write(records)
                }
            } catch {
                ideasLog.error("the host records cannot be shared with the extension: \(String(describing: error), privacy: .public)")
            }
        }
        model.ideasReady = { [weak model, weak ideas, weak talk] recordID in
            guard let model, recordID == model.hosts.first?.id else { return }
            ideas?.connected()
            if let settings = talk?.settings { readVoiceSettings(settings, model: model) }
        }
        return (ideas, talk)
    }

    // The connection's ready event precedes the host snapshot that establishes its epoch.
    @MainActor private static func readVoiceSettings(
        _ settings: VoiceSettingsStore, model: PhoneModel, waitingFor initial: PhoneMachineLink.ID? = nil
    ) {
        guard let link = IdeasHost.firstLink(model) else { return }
        let target = link.id
        if let initial {
            guard target.source == initial.source, target.device == initial.device,
                  target.commandGeneration == initial.commandGeneration else { return }
        }
        if link.host.catchingUp {
            _ = withObservationTracking {
                model.hosts.first?.catchingUp
            } onChange: {
                Task { @MainActor [weak settings, weak model] in
                    guard let model, let settings else { return }
                    readVoiceSettings(settings, model: model, waitingFor: target)
                }
            }
        } else {
            Task {
                guard settings.host.retryMachine?() == target else { return }
                await settings.connected()
            }
        }
    }

    /// The values of the Ideas tab: every idea, newest first, in its
    /// section, the talks, the pill of the first record (no color while it
    /// shows a row), the notes of the lists, the talk and the voice settings.
    /// Card A1501: the first photo of each row, from `pictures` when given.
    /// Card A1803: the posts, the line of the sync, the asks and Build it.
    /// Card A2803: Talk is dimmed while a dictation runs (`dictating`).
    static func ideasValues(
        ideas: IdeasStore, talk: VoiceTalk, hosts: [PhoneHost], now: Date, pictures: IdeaPhotoCache? = nil, dictating: Bool = false
    ) -> IdeasValues {
        let first = hosts.first
        let ready = ideas.hostReady
        let ownsTalk = talk.talkID == nil || talk.lastPart != nil
        let settings = talk.settings.settings
        let all = ideas.all
        let tiles = thumbs(of: all, pictures: pictures)
        var values = IdeasValues(
            host: first.map { machine(of: $0.record) } ?? PhoneMachine(name: "", shortName: "", color: PhoneTheme.Color.mute),
            hostMuted: first?.row != nil,
            sections: IdeasScreen.sections(
                all, pending: Set(ideas.pending.map(\.ideaID)), now: now,
                tile: { tiles[$0.photoID] ?? IdeaPhotoTile(id: $0.photoID, width: $0.width, height: $0.height) }),
            note: IdeasScreen.note(list: ideas.list, hostReady: ready, hostName: ideas.hostName),
            talk: IdeasTalkValues(
                phase: talk.phase, lines: ownsTalk ? talk.transcript : [], end: ownsTalk ? talk.end : nil,
                title: !ownsTalk || talk.phase == .idle ? nil : talk.title,
                resumable: ownsTalk && talk.resumable && talk.talkID != nil, host: ideas.hostName,
                unavailable: talkUnavailable(first) ?? (dictating ? talkWaitsForDictation : nil)),
            voice: IdeasVoiceValues(voiceName: settings.voiceName, music: settings.music),
            talks: TalksPage.sections(ideas.talks, now: now),
            talksNote: IdeasScreen.note(list: ideas.talksList, hostReady: ready, hostName: ideas.hostName),
            stale: !ready && (ideas.list == .loaded || ideas.talksList == .loaded))
        ideas.x.fill(&values, now: now)
        if first?.state != .ready || first?.catchingUp == true || values.hostMuted || values.stale {
            values.bookmarks = nil
            values.ideaBuildVersion = nil
        }
        values.askRetries = ideas.x.retries
        return values
    }

    /// The first photo of each idea at the size of a row, as `pictures` has it.
    static func thumbs(of ideas: [PhoneIdea], pictures: IdeaPhotoCache?) -> [String: IdeaPhotoTile] {
        guard let pictures else { return [:] }
        var tiles: [String: IdeaPhotoTile] = [:]
        for photo in ideas.compactMap(\.photos.first) { tiles[photo.photoID] = pictures.tile(photo, .thumb) }
        return tiles
    }

    /// "Talk needs charlot. <the line of the Workspaces tab for it>" while
    /// the connection of the ideas host is not ready (CONTRACTS-11.md 7.3);
    /// nil while it is.
    static func talkUnavailable(_ host: PhoneHost?) -> String? {
        guard let host, host.state != .ready else { return nil }
        let name = host.record.name.isEmpty ? "your Mac" : host.record.name
        let reason: String
        if let row = hostRow(of: host) {
            reason = PairingTexts.hostText(row.row, name: row.name)
        } else if host.state == .connecting || host.state == .handshaking {
            reason = "Connecting to \(name)…"
        } else {
            reason = "\(name) is not connected."
        }
        return "Talk needs \(name). \(reason)"
    }

    /// The line under a dimmed Talk while a chat dictates (CONTRACTS-28.md
    /// 4.3): the phone has one mic.
    static let talkWaitsForDictation = "Talk is off while you dictate in a chat."

    /// The actions of the Ideas tab: Talk, Stop and Resume on the talk,
    /// Return in the field saves a typed idea, a row opens its idea or its
    /// talk, the row of the voice settings opens the sheet. Card A1803: a
    /// post's row opens it, a started ask opens its workspace.
    static func ideasActions(
        ideas: IdeasStore, talk: VoiceTalk, open: @escaping @MainActor @Sendable (String) -> Void,
        openTalk: @escaping @MainActor @Sendable (String) -> Void = { _ in }, voice: @escaping @MainActor @Sendable () -> Void = {},
        compose: @escaping @MainActor @Sendable (String) -> Void = { _ in },
        loadPhoto: @escaping @MainActor @Sendable (String) async -> Void = { _ in },
        openPost: @escaping @MainActor @Sendable (String) -> Void = { _ in }, openAsk: @escaping @MainActor @Sendable (String) -> Void = { _ in }
    ) -> IdeasActions {
        let controls = TalkControls(talk, open: open)
        var actions = IdeasActions(
            controls: controls,
            talk: { talk.start() },
            stop: { controls?.end() },
            save: { text in
                guard let idea = PhoneIdea.typed(text, id: BastionID.make(), now: Date()) else { return false }
                ideas.saveFromScreen(idea)
                return true
            },
            open: open,
            refresh: { await ideas.refreshAll() },
            resume: { resumeLast(talk: talk, ideas: ideas) },
            openTalk: openTalk,
            voice: voice,
            compose: compose,
            loadPhoto: loadPhoto, openPost: openPost, openAsk: openAsk)
        ideas.x.fill(&actions)
        actions.canBuildIdea = { [ideas] target, request in ideas.canBuildIdea(target, request: request) }
        let x = ideas.x
        let owner = x.hostVersion
        actions.retryDraft = { id in owner == x.hostVersion ? x.retryDraft(id) : nil }
        actions.startRetry = { draft, request, askID in try await x.startRetry(draft, request: request, askID: askID) }
        actions.resendRetry = { id in
            guard owner == x.hostVersion else { return }
            await x.resendRetry(id)
        }
        return actions
    }

    /// Resume under the end line: the talk that just ended, with its title
    /// when the list knows it.
    static func resumeLast(talk: VoiceTalk, ideas: IdeasStore) {
        guard let talkID = talk.talkID else { return }
        let title = talk.title ?? ideas.talks.first { $0.talkID == talkID }?.title ?? ""
        talk.resume(talkID: talkID, title: title)
    }

    /// Whether Resume of a talk screen can run now. Card A2803: not while a
    /// dictation holds the mic.
    static func talkResume(ideas: IdeasStore, talk: VoiceTalk, dictating: Bool = false) -> TalkResume {
        if talk.isRunning { return .talking }
        if dictating { return .dictating }
        return ideas.hostReady ? .ready : .needsHost(ideas.hostName)
    }

    /// What the Voice sheet shows, from the settings of the host.
    static func voiceSheetValues(talk: VoiceTalk, ideas: IdeasStore) -> VoiceSheetValues {
        let store = talk.settings
        return VoiceSheetValues(
            music: store.settings.music, voiceID: store.settings.voiceID, voiceName: store.settings.voiceName, voices: store.voices,
            list: store.voicesList, ready: ideas.hostReady && store.canEdit, host: ideas.hostName, failure: store.failure, dictation: store.dictation,
            dictationList: store.dictationList)
    }

    static func voiceSheetActions(talk: VoiceTalk) -> VoiceSheetActions {
        let store = talk.settings
        let target = store.host.retryMachine?()
        let current: @MainActor @Sendable () -> Bool = {
            store.canEdit && store.host.retryMachine?() == target
        }
        return VoiceSheetActions(
            music: { if current() { store.setMusic($0) } },
            choose: { if current() { store.choose($0) } },
            load: { if current() { await store.loadVoices() } }, closed: { store.stopPreview() },
            loadDictation: { if current() { await store.loadDictation() } },
            chooseDictation: { if current() { store.chooseDictation($0) } })
    }
}

extension View {
    /// One tab of the root: on screen, or kept alive out of sight, with no
    /// touch and no VoiceOver.
    func phoneTab(shown: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}
