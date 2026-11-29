import Foundation

// Shared change S1 of part 7 (lead). The commands of part 7
// (CONTRACTS-7.md section 8), as calls of a connection, as
// `ChatCommands.swift` does. Each needs a connection of version 2: the host
// answers `INVALID_ARGUMENT` on version 1 (2.4), and the caller does not
// send them there. An error of the host is thrown as `CommandError`.

extension Connection {
    /// Makes a new pairing offer, in place of the one that lives
    /// (CONTRACTS-7.md 4.2). Only from an approver (a token device). The
    /// answer holds the code and the link: show them, never log them.
    public func beginPairing() async throws -> BNPairingOffer {
        guard case .pairingOffer(let offer) = try await result(of: .beginPairing(BNBeginPairing())) else { throw Self.otherKind }
        return offer
    }

    /// Ends the offer `offerID` when it still lives (4.2). `done` also for
    /// an offer that ended already.
    public func endPairing(offerID: String) async throws {
        var end = BNEndPairing()
        end.offerID = offerID
        try await deviceDone(.endPairing(end))
    }

    /// Allows or denies the device that asks on the offer (4.5).
    public func answerPair(offerID: String, deviceID: String, decision: BNPairDecision) async throws {
        var answer = BNAnswerPair()
        answer.offerID = offerID
        answer.deviceID = deviceID
        answer.decision = decision
        try await deviceDone(.answerPair(answer))
    }

    /// Gives the host the push token of this device (7.3). `token` is the
    /// device token as lower-case hex; `topic` the bundle ID of the app.
    public func registerPush(token: String, environment: BNPushEnvironment, topic: String) async throws {
        var register = BNRegisterPush()
        register.token = token
        register.environment = environment
        register.topic = topic
        try await deviceDone(.registerPush(register))
    }

    /// Takes the push token of this device back (7.3).
    public func removePush() async throws {
        try await deviceDone(.removePush(BNRemovePush()))
    }

    /// What this device shows now (7.4). `chatID` empty: no chat in front.
    public func setPresence(active: Bool, chatID: String = "") async throws {
        var presence = BNSetPresence()
        presence.active = active
        presence.chatID = chatID
        try await deviceDone(.setPresence(presence))
    }

    private func deviceDone(_ command: BNCommand.OneOf_Body) async throws {
        guard case .done = try await result(of: command) else { throw Self.otherKind }
    }
}
