import Foundation

extension BNDeleteIdea {
    /// Saved ideas allow older UUIDs as well as IDs made by the current app.
    public init?(savedID: String, createdMs: Int64, editedMs: Int64) {
        guard let id = UUID(uuidString: savedID),
              id.uuidString.lowercased().utf8.elementsEqual(savedID.utf8),
              createdMs > 0, editedMs >= 0 else { return nil }
        self.init()
        self.ideaID = savedID
        self.createdMs = createdMs
        self.editedMs = editedMs
    }
}
