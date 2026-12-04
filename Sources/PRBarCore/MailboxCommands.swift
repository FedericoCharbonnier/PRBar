import Foundation

/// `prbar mailbox` (spec 2026-12-04-prbar-buzon-cli): the store's side of each command, with the same methods the UI
/// uses (Settings › Buzón, the list, Auto-respuesta, Reanudar). `AppModel` forwards `MailboxActions` here; only
/// `mailboxOpen` needs the app (the popover). Errors are `CommandFailure`s in English, like the rest of `prbar`.
@MainActor
extension MailboxStore {
    public static let notConfiguredMessage =
        "The Buzón isn’t set up: run `prbar mailbox url <URL>` and `prbar mailbox token`."
    public static let rejectedTokenMessage = "The Buzón rejected the token: save a new one with `prbar mailbox token`."

    // MARK: Settings › Buzón

    public func mailboxShow() -> MailboxInfo {
        let state: MailboxConnectionState
        var problem: String?
        switch connection {
        case .notConfigured: state = .notConfigured
        case .connecting: state = .connecting
        case .connected: state = .connected
        case .offline(let message):
            state = .offline
            problem = message
        case .invalidToken: state = .invalidToken
        }
        return MailboxInfo(serverURL: settings?.serverURL, hasToken: hasToken, configured: isConfigured, connection: state,
                           problem: problem, user: me, waiting: isConfigured ? badgeCount : 0, lastRefresh: lastRefresh)
    }

    /// Saves the server's URL (the token stays); the store starts over.
    public func mailboxSetURL(url: String) throws -> MailboxInfo {
        guard MailboxSettings.baseURL(url) != nil else {
            throw CommandFailure(.invalidUsage, "“\(url)” isn’t a Buzón URL (http or https, with a host).")
        }
        do {
            try saveSettings(serverURL: url, token: nil)
        } catch {
            throw commandFailure(error)
        }
        return mailboxShow()
    }

    /// "Guardar y probar" with a new token: saved in the Keychain (with the saved URL, or the default one), then tested.
    /// A failed test leaves it saved and says so.
    public func mailboxTokenSet(token: String) async throws -> MailboxCheckInfo {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw CommandFailure(.invalidUsage, "No token.") }
        do {
            try saveSettings(serverURL: settings?.serverURL ?? MailboxSettings.defaultServerURL, token: token)
        } catch {
            throw commandFailure(error)
        }
        do {
            return try await mailboxCheck()
        } catch let failure as CommandFailure {
            throw CommandFailure(failure.code, "Token saved, but the test failed: " + failure.message)
        }
    }

    /// "Probar conexión" with the saved URL and token.
    public func mailboxCheck() async throws -> MailboxCheckInfo {
        guard let url = settings?.serverURL, hasToken else { throw CommandFailure(.invalidState, Self.notConfiguredMessage) }
        switch await testConnection(serverURL: url, token: nil) {
        case .success(let name): return MailboxCheckInfo(user: name, serverURL: url)
        case .failure(let error): throw commandFailure(error)
        }
    }

    /// "Borrar configuración…" (the CLI already confirmed).
    public func mailboxClear() throws {
        guard settings != nil || hasToken else {
            throw CommandFailure(.invalidState, "The Buzón isn’t set up: there’s nothing to delete.")
        }
        do {
            try clearSettings()
        } catch {
            throw commandFailure(error)
        }
    }

    // MARK: Charlas

    /// The popover's list after a query (as when it opens): Abiertas by default, Te esperan, Cerradas.
    public func mailboxList(filter: MailboxListFilter?) async throws -> [CharlaInfo] {
        try await refreshForCommand()
        let shown: CharlaFilter = switch filter {
        case .waiting?: .waitingOnMe
        case .closed?: .closed
        case .open?, nil: .open
        }
        return shown.apply(charlas, needsAttention: needsAttention).map(charlaInfo)
    }

    /// Asks the popover to show the charla (`openRequest`); `show` puts the popover on screen.
    public func mailboxOpen(id: String, show: () -> Bool) async throws -> MailboxOpenInfo {
        let charla = try await charlaForCommand(id)
        openRequest = charla.id
        return MailboxOpenInfo(charla: charlaInfo(charla), shown: show())
    }

    /// Auto-respuesta's Guardar from the terminal: my settings in that charla, changing only what's given. Without
    /// `pauses`, the current ones come from the charla's detail (which marks it read, like opening it).
    public func mailboxAuto(id: String, enabled: Bool, maxTurns: Int?, pauses: [MailboxPauseName]?) async throws -> CharlaAutoInfo {
        let range = MailboxAutoSettings.maxTurnsRange
        if let maxTurns, !range.contains(maxTurns) {
            throw CommandFailure(.invalidUsage, "--max goes from \(range.lowerBound) to \(range.upperBound).")
        }
        let charla = try await charlaForCommand(id)
        guard charla.isOpen else { throw CommandFailure(.invalidState, "“\(charla.title)” is closed.") }
        if enabled, let reason = responderUnavailableReason {
            throw CommandFailure(.invalidState, "Your Claude can’t reply on its own: \(reason)")
        }
        var settings: MailboxAutoSettings
        if let pauses {
            settings = MailboxAutoSettings(enabled: enabled, maxTurns: charla.myAuto.maxTurns,
                                           pauseOnObjection: pauses.contains(.objection),
                                           pauseOnCloseProposal: pauses.contains(.close),
                                           pauseOnUnsure: pauses.contains(.unsure))
        } else {
            let detail: CharlaDetail
            do {
                detail = try await fetchDetail(id)
            } catch {
                throw commandFailure(error, charla: id)
            }
            settings = me.flatMap { detail.autoSettings(of: $0) }
                ?? MailboxAutoSettings(enabled: charla.myAuto.enabled, maxTurns: charla.myAuto.maxTurns)
        }
        settings.enabled = enabled
        if let maxTurns { settings.maxTurns = maxTurns }
        let saved: MailboxAutoSettings
        do {
            saved = try await saveAuto(settings, for: id, contextFolder: contextFolder(for: id))
        } catch {
            throw commandFailure(error, charla: id)
        }
        let savedPauses: [MailboxPauseName] = [saved.pauseOnObjection ? .objection : nil,
                                                saved.pauseOnCloseProposal ? .close : nil,
                                                saved.pauseOnUnsure ? .unsure : nil].compactMap { $0 }
        return CharlaAutoInfo(id: id, title: charla.title, enabled: saved.enabled, maxTurns: saved.maxTurns,
                              pauses: savedPauses, contextFolder: contextFolder(for: id))
    }

    /// "Reanudar": only a paused charla (the button shows only then).
    public func mailboxResume(id: String) async throws -> CharlaInfo {
        let charla = try await charlaForCommand(id)
        guard charla.isOpen, charla.status == .paused || charla.pausedReason != nil else {
            throw CommandFailure(.invalidState, "“\(charla.title)” isn’t paused.")
        }
        do {
            try await resume(id)
        } catch {
            throw commandFailure(error, charla: id)
        }
        return charlaInfo(charlas.first { $0.id == id } ?? charla)
    }

    /// The folder my Claude may read in that charla (`path` nil = none). Only local; `path` must be a folder.
    public func mailboxFolder(id: String, path: String?) async throws -> MailboxFolderInfo {
        let path = path.map { ($0 as NSString).expandingTildeInPath }
        if let path {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw CommandFailure(.invalidUsage, "“\(path)” isn’t a folder.")
            }
        }
        let charla = try await charlaForCommand(id)
        do {
            try setContextFolder(path, for: charla.id)
        } catch {
            throw commandFailure(error)
        }
        return MailboxFolderInfo(id: charla.id, contextFolder: contextFolder(for: charla.id))
    }

    // MARK: Helpers

    /// A row of `prbar mailbox list`: the popover's chip, as a stable value.
    public func charlaInfo(_ charla: CharlaSummary) -> CharlaInfo {
        let autoFailed = charla.isOpen && failedAutoTurns[charla.id] == charla.turnKey
        let chip: CharlaInfo.Chip = switch CharlaChip(charla, autoFailed: autoFailed) {
        case .reply: .reply
        case .confirm: .confirm
        case .auto: .auto
        case .paused: .paused
        case .answered: .answered
        case .closed: .closed
        case .autoFailed: .autoFailed
        }
        let last = charla.lastTurn.map {
            CharlaTurnInfo(author: $0.author, kind: $0.kind.rawValue, auto: $0.auto,
                           preview: UntrustedText.singleLine($0.preview, limit: 200), createdAt: MailboxDate.parse($0.createdAt))
        }
        return CharlaInfo(id: charla.id, title: charla.title, author: charla.author, participants: charla.participants,
                          others: MailboxNames.others(charla, me: me), status: charla.status.rawValue, chip: chip, pausedReason: charla.pausedReason?.rawValue,
                          myAuto: charla.myAuto.enabled, autoTurn: charla.autoStreak, autoMaxTurns: charla.myAuto.maxTurns,
                          unread: charla.unread, waitingOnMe: needsAttention(charla), running: isRunning(charla.id),
                          note: runNotes[charla.id], lastTurn: last, contextFolder: contextFolder(for: charla.id),
                          updatedAt: charla.updatedDate)
    }

    /// A query now (like opening the popover). Fails instead of showing an old list.
    private func refreshForCommand() async throws {
        guard isConfigured else { throw CommandFailure(.invalidState, Self.notConfiguredMessage) }
        // After a 401 the popover doesn't query either, until the token changes.
        if connection != .invalidToken { await refresh() }
        switch connection {
        case .invalidToken: throw CommandFailure(.invalidState, Self.rejectedTokenMessage)
        case .offline(let message): throw CommandFailure(.failed, "Can’t reach the Buzón: \(message)")
        case .notConfigured: throw CommandFailure(.invalidState, Self.notConfiguredMessage)
        case .connecting, .connected: break
        }
    }

    private func charlaForCommand(_ id: String) async throws -> CharlaSummary {
        try await refreshForCommand()
        guard let charla = charlas.first(where: { $0.id == id }) else {
            throw CommandFailure(.notFound, "No charla “\(id)”. `prbar mailbox list` shows the ids (`--closed` the closed ones).")
        }
        return charla
    }

    /// A store or server error → the command's failure, without the token.
    public func commandFailure(_ error: Error, charla id: String? = nil) -> CommandFailure {
        if let failure = error as? CommandFailure { return failure }
        let secrets = [tokenForRedaction].compactMap { $0 }
        guard let mailbox = error as? MailboxError else {
            return CommandFailure(.failed, Redactor.redact(error.localizedDescription, secrets: secrets))
        }
        let detail = Redactor.redact(mailbox.message, secrets: secrets)
        let suffix = detail.isEmpty ? "." : ": \(detail)"
        switch mailbox.code {
        case .unauthorized:
            return CommandFailure(.invalidState, Self.rejectedTokenMessage)
        case .network:
            return CommandFailure(.failed, "Can’t reach the Buzón" + (detail.isEmpty ? "." : " (\(detail))."))
        case .notFound:
            return CommandFailure(.notFound, id.map { "No charla “\($0)” on the Buzón." } ?? "The Buzón answered 404: check the URL.")
        case .invalid:
            return CommandFailure(.invalidUsage, "The Buzón refused it" + suffix)
        case .forbidden:
            return CommandFailure(.invalidState, "The Buzón doesn’t let you do that" + suffix)
        case .closed:
            return CommandFailure(.invalidState, "The charla is closed.")
        default:
            return CommandFailure(mailbox.status == 409 ? .invalidState : .failed,
                                  Redactor.redact(mailbox.localizedDescription, secrets: secrets))
        }
    }
}
