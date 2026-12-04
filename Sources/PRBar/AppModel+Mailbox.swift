import PRBarCore

/// `prbar mailbox` (spec 2026-12-04-prbar-buzon-cli): the same `MailboxStore` the Buzón's screens use.
extension AppModel: MailboxActions {
    func mailboxShow() -> MailboxInfo { mailbox.mailboxShow() }

    func mailboxSetURL(url: String) throws -> MailboxInfo { try mailbox.mailboxSetURL(url: url) }

    func mailboxTokenSet(token: String) async throws -> MailboxCheckInfo { try await mailbox.mailboxTokenSet(token: token) }

    func mailboxCheck() async throws -> MailboxCheckInfo { try await mailbox.mailboxCheck() }

    func mailboxClear() throws { try mailbox.mailboxClear() }

    func mailboxList(filter: MailboxListFilter?) async throws -> [CharlaInfo] { try await mailbox.mailboxList(filter: filter) }

    /// Like a notification click: the popover shows the charla.
    func mailboxOpen(id: String) async throws -> MailboxOpenInfo {
        try await mailbox.mailboxOpen(id: id) {
            let shown = showPopover?() ?? false
            if !shown { AppLog.write("Couldn’t show PRBar’s popover.") }
            return shown
        }
    }

    func mailboxAuto(id: String, enabled: Bool, maxTurns: Int?, pauses: [MailboxPauseName]?) async throws -> CharlaAutoInfo {
        try await mailbox.mailboxAuto(id: id, enabled: enabled, maxTurns: maxTurns, pauses: pauses)
    }

    func mailboxResume(id: String) async throws -> CharlaInfo { try await mailbox.mailboxResume(id: id) }

    func mailboxFolder(id: String, path: String?) async throws -> MailboxFolderInfo {
        try await mailbox.mailboxFolder(id: id, path: path)
    }
}
