import Foundation

// Card A1800 (CONTRACTS-18.md 8.2). The commands of part 18 as calls of a
// connection: the Vault, X, Build it and Asks. Each one waits for its result
// over any reconnect, as `Connection.run` does (`ChatCommands.swift`).

/// What a Build it starts from (CONTRACTS-18.md 5.1).
public enum BuildSource: Equatable, Sendable {
    case idea(String)
    case xPost(String)
}

extension Connection {
    // MARK: The Vault (section 2)

    /// Every row of the Vault, values masked.
    public func listVault() async throws -> BNVault {
        guard case .vault(let vault) = try await result(of: .listVault(BNListVault())) else { throw Self.otherKind }
        return vault
    }

    /// `keyID` "x_client_id" or "elevenlabs" sets that row; empty adds a key
    /// of the owner's named `name`; the UUID of a stored key replaces it.
    /// The Mac app only (an approver).
    public func setVaultKey(_ keyID: String, name: String = "", value: String) async throws -> BNVault {
        var set = BNSetVaultKey()
        set.keyID = keyID
        set.name = name
        set.value = value
        guard case .vault(let vault) = try await result(of: .setVaultKey(set)) else { throw Self.otherKind }
        return vault
    }

    /// Clears a built-in row, or removes a key of the owner's.
    public func removeVaultKey(_ keyID: String) async throws -> BNVault {
        var remove = BNRemoveVaultKey()
        remove.keyID = keyID
        guard case .vault(let vault) = try await result(of: .removeVaultKey(remove)) else { throw Self.otherKind }
        return vault
    }

    /// Changes a provider's priority list and returns the host's masked Vault.
    public func changeVaultPool(_ change: BNChangeVaultPool) async throws -> BNVault {
        guard case .vault(let vault) = try await result(of: .changeVaultPool(change)) else { throw Self.otherKind }
        return vault
    }

    // MARK: X (sections 3 and 4)

    /// The address to open in the browser, for the loopback port of the Mac
    /// app (`Limits.xLoginPort`).
    public func beginXLogin(redirectPort: UInt16 = Limits.xLoginPort) async throws -> BNXLogin {
        var begin = BNBeginXLogin()
        begin.redirectPort = UInt32(redirectPort)
        guard case .xLogin(let login) = try await result(of: .beginXLogin(begin)) else { throw Self.otherKind }
        return login
    }

    /// The code and state of X's redirect.
    public func finishXLogin(code: String, state: String) async throws -> BNXAccount {
        var finish = BNFinishXLogin()
        finish.code = code
        finish.state = state
        guard case .xAccount(let account) = try await result(of: .finishXLogin(finish)) else { throw Self.otherKind }
        return account
    }

    public func signOutX() async throws -> BNXAccount {
        guard case .xAccount(let account) = try await result(of: .signOutX(BNSignOutX())) else { throw Self.otherKind }
        return account
    }

    public func readXAccount() async throws -> BNXAccount {
        guard case .xAccount(let account) = try await result(of: .readXAccount(BNReadXAccount())) else { throw Self.otherKind }
        return account
    }

    /// Reads the new bookmarks, one at a time, and stops at the first known
    /// one (CONTRACTS-18.md 4.1).
    public func syncX() async throws -> BNXSync {
        guard case .xSync(let sync) = try await result(of: .syncX(BNSyncX())) else { throw Self.otherKind }
        return sync
    }

    /// `beforeSeq` 0: from the newest. `folderID` and `category` empty: every post. `unread`: only those not read
    /// (CONTRACTS-18.md 11.2).
    public func listXPosts(beforeSeq: Int64 = 0, folderID: String = "", category: String = "", unread: Bool = false) async throws -> BNXPosts {
        var list = BNListXPosts()
        list.beforeSeq = beforeSeq
        list.folderID = folderID
        list.category = category
        list.unread = unread
        guard case .xPosts(let posts) = try await result(of: .listXPosts(list)) else { throw Self.otherKind }
        return posts
    }

    /// Marks a post read or not read (CONTRACTS-18.md 11.3). The answer holds the post as it is now, and the
    /// categories and unread count of the host.
    public func markXPost(_ postID: String, read: Bool) async throws -> BNXPosts {
        var mark = BNMarkXPost()
        mark.postID = postID
        mark.read = read
        guard case .xPosts(let posts) = try await result(of: .markXPost(mark)) else { throw Self.otherKind }
        return posts
    }

    /// Files a post in a category; empty takes it out of its category.
    public func markXPost(_ postID: String, category: String) async throws -> BNXPosts {
        var mark = BNMarkXPost()
        mark.postID = postID
        mark.category = category
        guard case .xPosts(let posts) = try await result(of: .markXPost(mark)) else { throw Self.otherKind }
        return posts
    }

    /// One chunk of a downloaded photo or video, from `offset`.
    public func readXMedia(_ mediaKey: String, offset: UInt64 = 0, preview: Bool = false) async throws -> BNXMediaChunk {
        var read = BNReadXMedia()
        read.mediaKey = mediaKey
        read.offset = offset
        read.preview = preview
        guard case .xMediaChunk(let chunk) = try await result(of: .readXMedia(read)) else { throw Self.otherKind }
        return chunk
    }

    /// The whole of a downloaded photo or video, read chunk after chunk.
    public func readWholeXMedia(_ mediaKey: String, preview: Bool = false) async throws -> (data: Data, mediaType: String) {
        var data = Data()
        var mediaType = ""
        while true {
            let chunk = try await readXMedia(mediaKey, offset: UInt64(data.count), preview: preview)
            mediaType = chunk.mediaType
            data.append(chunk.data)
            if chunk.data.isEmpty || UInt64(data.count) >= chunk.totalBytes { return (data, mediaType) }
        }
    }

    // MARK: Build it and Asks (section 5)

    /// `askID` is made here, by the client: the same ID sent again gets the
    /// stored ask. `agent`, `model`, `effort` empty: the defaults of
    /// `create_chat`.
    public func startBuild(
        _ source: BuildSource, projectID: String, agent: String = "", model: String = "", effort: String = "", note: String = "",
        askID: String = BastionID.make()
    ) async throws -> BNAsk {
        var start = BNStartBuild()
        start.askID = askID
        switch source {
        case .idea(let id): start.ideaID = id
        case .xPost(let id): start.xPostID = id
        }
        start.projectID = projectID
        start.agent = agent
        start.model = model
        start.effort = effort
        start.note = note
        guard case .ask(let ask) = try await result(of: .startBuild(start)) else { throw Self.otherKind }
        return ask
    }

    /// Every ask, newest first.
    public func listAsks() async throws -> [BNAsk] {
        guard case .asks(let asks) = try await result(of: .listAsks(BNListAsks())) else { throw Self.otherKind }
        return asks.asks
    }
}
