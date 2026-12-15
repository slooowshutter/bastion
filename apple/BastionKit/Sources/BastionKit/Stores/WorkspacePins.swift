extension BNWorkspace {
    /// An absent decision and an explicit unpin both leave this workspace in its group.
    public var isPinned: Bool { hasPin && pin.changedMs != 0 && pin.pinned }

    var acceptsPinChange: Bool {
        BastionID.isValid(workspaceID) && !projectID.isEmpty && !projectID.contains(where: \.isWhitespace)
            && createdMs > 0 && state == .ready && !hasError && archivedMs == 0
            && movedToHostID.isEmpty && movedMs == 0 && moveID.isEmpty
            && (!hasPin || pin.changedMs > 0)
    }

    func samePinTarget(as displayed: BNWorkspace) -> Bool {
        workspaceID == displayed.workspaceID && projectID.utf8.elementsEqual(displayed.projectID.utf8)
            && createdMs == displayed.createdMs && branch.utf8.elementsEqual(displayed.branch.utf8)
    }
}

extension WorkState {
    /// Ignore unrelated title, progress and grouping updates while a menu is open.
    public func workspacePinTarget(_ displayed: BNWorkspace) -> BNWorkspace? {
        guard supportsWorkspacePins, displayed.acceptsPinChange else { return nil }
        var matches = workspaces.lazy.filter { $0.workspaceID == displayed.workspaceID }.makeIterator()
        guard let current = matches.next(), matches.next() == nil,
              current.acceptsPinChange, current.samePinTarget(as: displayed),
              current.hasPin == displayed.hasPin, current.pin == displayed.pin else { return nil }
        return current
    }
}
