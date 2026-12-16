import SwiftProtobuf

// Each envelope can be printed independently, before the host verifies its endpoint.
extension BNSetVaultKey {
    public var debugDescription: String { "SetVaultKey(<redacted>)" }
}

extension BNSetVoiceKey {
    public var debugDescription: String { "SetVoiceKey(<redacted>)" }
}

extension BNSetVoiceProvider {
    public var debugDescription: String { "SetVoiceProvider(<redacted>)" }
}

extension BNCheckedVaultEdit.OneOf_Action: CustomDebugStringConvertible {
    public var debugDescription: String { "CheckedVaultEdit.Action(<redacted>)" }
}

extension BNCheckedVaultEdit {
    public var debugDescription: String { "CheckedVaultEdit(<redacted>)" }
}

extension BNReviewedVaultEdit.OneOf_Action: CustomDebugStringConvertible {
    public var debugDescription: String { "ReviewedVaultEdit.Action(<redacted>)" }
}

extension BNReviewedVaultEdit {
    public var debugDescription: String { "ReviewedVaultEdit(<redacted>)" }
}

extension BNReplaceVaultOriginal {
    public var debugDescription: String { "ReplaceVaultOriginal(<redacted>)" }
}

extension BNConfigureElevenLabs {
    public var debugDescription: String { "ConfigureElevenLabs(<redacted>)" }
}

extension BNConfigureVoiceProvider {
    public var debugDescription: String { "ConfigureVoiceProvider(<redacted>)" }
}

extension BNChangeVaultPool.OneOf_Action: CustomDebugStringConvertible {
    public var debugDescription: String { "ChangeVaultPool.Action(<redacted>)" }
}

extension BNChangeVaultPool {
    public var debugDescription: String { "ChangeVaultPool(<redacted>)" }
}
