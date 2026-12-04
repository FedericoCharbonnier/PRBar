import Foundation

/// The connection to the mailbox, for the popover's footer and Settings › Buzón.
public enum MailboxConnection: Equatable, Sendable {
    /// No `AppConfig.mailbox` or no token: the popover shows no icon.
    case notConfigured
    /// Configured, first query not answered yet.
    case connecting
    case connected
    /// The last query failed (no connection, server down…): the list keeps the last loaded charlas ("sin conexión").
    case offline(String)
    /// 401: polling stopped until the token changes ("token inválido").
    case invalidToken
}

/// The Buzón in PRBar (spec PRBar "Núcleo"): polls `GET /api/charlas` every 30 s while the app runs (and on demand),
/// counts what needs me (`badgeCount`), notifies once per charla and turn, loads details, and runs the user's Claude
/// (`MailboxResponder`) for drafts and auto-replies, one at a time, never two for the same charla.
///
/// The UI reads the `@Published` state and calls the methods below; nothing here is SwiftUI.
@MainActor
public final class MailboxStore: ObservableObject {
    /// The token's key in the Keychain.
    public static let tokenKey = "mailbox.token"
    public static let pollInterval: TimeInterval = 30
    /// After `networkErrorsBeforeBackoff` network errors in a row.
    public static let backoffInterval: TimeInterval = 120
    public static let networkErrorsBeforeBackoff = 3
    /// The scheduler key of "Armar propuesta" (Nueva charla); charla runs use the charla's id.
    public static let newCharlaKey = "new-charla"
    /// A `too_soon` turn is posted again after this wait, at most `maxReposts` times (same turn, no new Claude run).
    public static let tooSoonWait: TimeInterval = 30
    public static let maxReposts = 2
    /// What an auto-reply that failed leaves on the charla (spec "Errores").
    public static let autoFailedText = "No pude responder, revisalo vos."

    // MARK: State for the UI

    /// Open charlas plus the last 20 closed, newest first (as the server sends them). Kept while offline.
    @Published public private(set) var charlas: [CharlaSummary] = []
    /// My name on the mailbox (`GET /api/me`), for "Conectado como <nombre>".
    @Published public private(set) var me: String?
    @Published public private(set) var connection: MailboxConnection = .notConfigured
    /// Loaded details (`loadDetail`), by charla id.
    @Published public private(set) var details: [String: CharlaDetail] = [:]
    /// The last error loading a charla's detail, by id.
    @Published public private(set) var detailErrors: [String: String] = [:]
    /// Charlas whose responder is queued or running ("respondiendo…"); `newCharlaKey` while a proposal is drafted.
    @Published public private(set) var runningKeys: Set<String> = []
    /// Drafts the responder returned (mode `draft`), by charla id, for the draft sheet.
    @Published public private(set) var drafts: [String: MailboxTurnDraft] = [:]
    /// The last responder problem of each charla (a failed draft, an auto-reply that couldn't be posted, a 409).
    @Published public private(set) var runNotes: [String: String] = [:]
    /// "Armar propuesta"'s result and error (Nueva charla).
    @Published public private(set) var proposalDraft: MailboxProposal?
    @Published public private(set) var proposalError: String?
    /// A notification click asked to show this charla; the popover shows it and sets it back to `nil`.
    @Published public var openRequest: String?
    @Published public private(set) var consecutiveNetworkErrors = 0
    @Published public private(set) var lastRefresh: Date?

    /// Charlas whose automatic reply failed on their current turn (`turnKey`), by id: they count in the badge and
    /// notify once, since with my auto on they'd otherwise wait invisibly. Cleared by `resume`, `saveAuto` and a new turn.
    @Published public private(set) var failedAutoTurns: [String: String] = [:]

    /// Open charlas that are paused, or my turn with my auto off (spec "badgeCount"), plus those whose auto-reply
    /// failed on the current turn.
    public var badgeCount: Int { charlas.filter(needsAttention).count }

    /// The badge's condition for one charla.
    public func needsAttention(_ charla: CharlaSummary) -> Bool {
        charla.needsMe || (charla.isOpen && failedAutoTurns[charla.id] == charla.turnKey)
    }
    public var settings: MailboxSettings? { configStore.config.mailbox }
    /// A server and a token: the popover shows the icon.
    public var isConfigured: Bool { settings?.baseURL != nil && hasToken }
    public private(set) var hasToken = false
    /// 30 s, or 2 min after 3 network errors in a row.
    public var currentPollInterval: TimeInterval {
        consecutiveNetworkErrors >= Self.networkErrorsBeforeBackoff ? Self.backoffInterval : Self.pollInterval
    }
    public var isPolling: Bool { pollTask != nil }
    public func isRunning(_ charlaID: String) -> Bool { runningKeys.contains(charlaID) }
    /// Why "Pedir borrador" and the auto-replies can't run (e.g. `claude` not found), or `nil`.
    public var responderUnavailableReason: String? {
        if case .failure(let error) = responder(cachedToken) { return error.localizedDescription }
        return nil
    }

    // MARK: Dependencies

    private let configStore: ConfigStore
    private let secrets: SecretStore
    private let makeAPI: @Sendable (URL, String) -> any MailboxAPI
    private let responder: @MainActor (_ token: String?) -> Result<any MailboxResponding, Error>
    private let notify: @MainActor ([PlannedNotification]) -> Void
    private let scheduler: JobScheduler<String>
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    private var cachedToken: String?
    private var pollTask: Task<Void, Never>?
    private var refreshing: Task<Void, Never>?
    /// Turns already notified (`CharlaSummary.turnKey`). Seeded without notifying by the first good query, like the
    /// PR notifications (no previous state to compare with).
    private var notifiedTurns: Set<String> = []
    private var seeded = false
    /// The turn each charla's last auto run answered (`turnKey`): never two automatic runs for the same turn, even if
    /// one failed or the server refused it (a 409 isn't retried).
    private var autoAttempted: [String: String] = [:]
    /// The run currently holding each key in `runningKeys`: a cancelled run that ends late doesn't touch a newer one.
    private var runTokens: [String: UUID] = [:]
    /// Bumped on every settings change: answers from the old server/token are dropped.
    private var generation = 0

    /// `makeAPI`: the client for a base URL and a token. `responder`: the responder with that token redacted, or why
    /// it can't run. `notify`: the app's notification path (`NotificationDelivery.deliver`).
    public init(configStore: ConfigStore, secrets: SecretStore,
                makeAPI: @escaping @Sendable (URL, String) -> any MailboxAPI = { MailboxClient(baseURL: $0, token: $1) },
                responder: @escaping @MainActor (_ token: String?) -> Result<any MailboxResponding, Error>,
                notify: @escaping @MainActor ([PlannedNotification]) -> Void,
                scheduler: JobScheduler<String>? = nil,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.configStore = configStore
        self.secrets = secrets
        self.makeAPI = makeAPI
        self.responder = responder
        self.notify = notify
        // One responder at a time, keyed by charla: never two runs for the same one.
        self.scheduler = scheduler ?? JobScheduler(maxConcurrent: 1)
        self.sleep = sleep
        hasToken = (try? secrets.exists(Self.tokenKey)) ?? false
        connection = isConfigured ? .connecting : .notConfigured
    }

    // MARK: Polling

    /// Starts polling (every `currentPollInterval`) if configured and not already polling. The app calls it once at launch.
    public func start() {
        guard pollTask == nil, isConfigured else { return }
        if connection == .notConfigured || connection == .invalidToken { connection = .connecting }
        let sleep = self.sleep
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // `self` is bound only while it's used: never across the sleep.
                guard let interval = await self?.pollOnce() else { return }
                do { try await sleep(interval) } catch { return }
            }
        }
    }

    /// One poll; the interval until the next, or nil to stop.
    private func pollOnce() async -> TimeInterval? {
        await refresh()
        guard pollTask != nil, connection != .invalidToken else { return nil }
        return currentPollInterval
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// The popover opened: a query now (the timer keeps its rhythm).
    public func popoverOpened() {
        guard isConfigured, connection != .invalidToken else { return }
        Task { await refresh() }
    }

    /// `GET /api/me` (once) and `GET /api/charlas`; then the notifications and the auto trigger. Concurrent calls share
    /// one query.
    public func refresh() async {
        if let refreshing { return await refreshing.value }
        let task = Task { await performRefresh() }
        refreshing = task
        await task.value
        refreshing = nil
    }

    private func performRefresh() async {
        guard let api = currentAPI() else {
            connection = .notConfigured
            return
        }
        let generation = self.generation
        do {
            if me == nil {
                let user = try await api.me()
                guard generation == self.generation else { return }
                me = user.name
            }
            let list = try await api.charlas()
            guard generation == self.generation else { return }
            charlas = list
            // A failure only counts while the charla is still on that turn.
            failedAutoTurns = failedAutoTurns.filter { id, key in list.contains { $0.id == id && $0.turnKey == key } }
            consecutiveNetworkErrors = 0
            connection = .connected
            lastRefresh = Date()
            planNotifications()
            triggerAutoReplies()
        } catch {
            guard generation == self.generation, !(error is CancellationError) else { return }
            handle(error, during: "query")
        }
    }

    /// Network errors count towards the backoff; a 401 stops polling.
    private func handle(_ error: Error, during action: String) {
        let message = redact(error.localizedDescription)
        AppLog.write("Buzón: \(action) failed: \(message)")
        guard let mailbox = error as? MailboxError else {
            connection = .offline(message)
            return
        }
        switch mailbox.code {
        case .unauthorized:
            connection = .invalidToken
            stop()
        case .network:
            consecutiveNetworkErrors += 1
            connection = .offline(message)
        default:
            if action == "query" { connection = .offline(message) }
        }
    }

    // MARK: Notifications

    private func planNotifications() {
        let needing = charlas.filter(needsAttention)
        guard seeded else {
            notifiedTurns.formUnion(needing.map(\.turnKey))
            seeded = true
            return
        }
        let fresh = needing.filter { !notifiedTurns.contains($0.turnKey) }
        notifiedTurns.formUnion(fresh.map(\.turnKey))
        guard !fresh.isEmpty, configStore.config.notifications.isOn(.mailbox) else { return }
        notify(fresh.map { Self.notification($0, autoFailed: failedAutoTurns[$0.id] == $0.turnKey) })
    }

    static func notification(_ charla: CharlaSummary, autoFailed: Bool = false) -> PlannedNotification {
        let body: String
        if autoFailed && !charla.needsMe {
            body = "Tu Claude no pudo responder, revisalo vos."
        } else if charla.status == .paused {
            body = "Pausada: " + (charla.pausedReason?.text ?? "revisala")
        } else if let last = charla.lastTurn {
            body = "Te toca responder · \(last.author): \(UntrustedText.singleLine(last.preview, limit: 140))"
        } else {
            body = "Te toca responder"
        }
        return PlannedNotification(kind: .mailbox, title: "Buzón: \(UntrustedText.singleLine(charla.title, limit: 120))",
                                   body: body, url: nil, event: "charla:\(charla.id)", mailboxCharlaID: charla.id)
    }

    // MARK: Auto trigger

    /// After each query: each charla on my turn, with my auto on, not paused, without a run in progress and not
    /// already answered automatically on this turn, gets an `auto` run (spec "Disparo automático"). The server
    /// enforces the limits and waits.
    private func triggerAutoReplies() {
        guard me != nil else { return }
        for charla in charlas where charla.wantsAutoReply && !scheduler.isActive(charla.id)
            && autoAttempted[charla.id] != charla.turnKey {
            guard case .success = responder(cachedToken) else { return }
            let previous = autoAttempted[charla.id]
            autoAttempted[charla.id] = charla.turnKey
            // Not taken (a re-post still holds the charla): tried again on a later query.
            if !enqueueRun(charlaID: charla.id, title: charla.title, mode: .auto, instruction: nil) {
                autoAttempted[charla.id] = previous
            }
        }
    }

    // MARK: Detail and actions

    /// `GET /api/charlas/:id` into `details` (it also marks it as read).
    public func loadDetail(_ charlaID: String) async {
        guard currentAPI() != nil else { return }
        _ = try? await fetchDetail(charlaID)
    }

    /// `loadDetail` that also returns the detail or throws (`prbar mailbox auto` reads my settings from it).
    @discardableResult
    public func fetchDetail(_ charlaID: String) async throws -> CharlaDetail {
        let api = try requireAPI()
        do {
            let detail = try await api.charla(id: charlaID)
            store(detail)
            detailErrors[charlaID] = nil
            return detail
        } catch {
            detailErrors[charlaID] = redact(error.localizedDescription)
            handle(error, during: "detail")
            throw error
        }
    }

    /// Asks my Claude for a draft of my next turn (the field under the charla is `instruction`). The result lands in
    /// `drafts[charlaID]`, a problem in `runNotes[charlaID]`. `false` if it couldn't start (already running, no
    /// `claude`, not configured).
    @discardableResult
    public func draft(for charlaID: String, instruction: String?) -> Bool {
        let title = charlas.first { $0.id == charlaID }?.title ?? details[charlaID]?.summary.title ?? charlaID
        return enqueueRun(charlaID: charlaID, title: title, mode: .draft, instruction: instruction)
    }

    public func discardDraft(for charlaID: String) {
        drafts[charlaID] = nil
    }

    /// Posts a manual turn (always `auto: false`, which also unpauses on the server); then reloads the charla and the list.
    @discardableResult
    public func send(_ turno: MailboxNewTurno, to charlaID: String) async throws -> MailboxPostedTurno {
        let api = try requireAPI()
        var manual = turno
        manual.auto = false
        do {
            let posted = try await api.postTurno(manual, charlaID: charlaID)
            drafts[charlaID] = nil
            runNotes[charlaID] = nil
            await reload(charlaID)
            return posted
        } catch {
            handle(error, during: "send")
            throw error
        }
    }

    /// The participants to choose from (`GET /api/users`), without me.
    public func users() async throws -> [String] {
        let api = try requireAPI()
        do {
            return try await api.users().map(\.name).filter { $0 != me }
        } catch {
            handle(error, during: "users")
            throw error
        }
    }

    /// "Armar propuesta": my Claude turns the free text into a proposal (`proposalDraft`, or `proposalError`). `false`
    /// if it couldn't start.
    @discardableResult
    public func draftProposal(to: [String], title: String, request: String, contextFolder: String?) -> Bool {
        guard !scheduler.isActive(Self.newCharlaKey), let me else {
            if me == nil { proposalError = "Todavía no hay conexión con el buzón." }
            return false
        }
        let responder: any MailboxResponding
        switch self.responder(cachedToken) {
        case .success(let value): responder = value
        case .failure(let error):
            proposalError = error.localizedDescription
            return false
        }
        proposalError = nil
        proposalDraft = nil
        let request = MailboxProposalRequest(me: me, to: to, title: title, request: request,
                                             contextFolder: Self.folderURL(contextFolder))
        let outcome = JobOutcomeSlot<Result<MailboxProposal, Error>>()
        let token = UUID()
        let finished: @MainActor (Result<Void, Error>) -> Void = { [weak self] _ in
            guard let self, self.endRun(Self.newCharlaKey, token: token) else { return }
            switch outcome.value {
            case .success(let proposal)?: self.proposalDraft = proposal
            case .failure(let error)?:
                if !(error is CancellationError) { self.proposalError = self.redact(error.localizedDescription) }
            case nil: break
            }
        }
        let accepted = scheduler.enqueue(Self.newCharlaKey, activity: .mailbox(title.isEmpty ? "Nueva charla" : title),
                                         onStart: {}, work: {
            do { outcome.value = .success(try await responder.proposal(request)) } catch { outcome.value = .failure(error) }
        }, onComplete: finished, onCancelledEnd: { [weak self] _ in _ = self?.endRun(Self.newCharlaKey, token: token) })
        if accepted { beginRun(Self.newCharlaKey, token: token) }
        return accepted
    }

    public func discardProposalDraft() {
        proposalDraft = nil
        proposalError = nil
    }

    /// `POST /api/charlas`; the context folder (if any) is saved locally for the new id. Returns the id.
    @discardableResult
    public func createCharla(to: [String], title: String, proposal: MailboxProposal, contextFolder: String?) async throws -> String {
        let api = try requireAPI()
        do {
            let id = try await api.createCharla(MailboxNewCharla(to: to, title: title, proposal: proposal))
            if Self.folderURL(contextFolder) != nil { try setContextFolder(contextFolder, for: id) }
            proposalDraft = nil
            proposalError = nil
            await refresh()
            return id
        } catch {
            handle(error, during: "create")
            throw error
        }
    }

    /// Auto-respuesta's Save: `PUT /api/charlas/:id/auto` (`maxTurns` clamped to 1…20) and the context folder locally.
    @discardableResult
    public func saveAuto(_ settings: MailboxAutoSettings, for charlaID: String, contextFolder: String?) async throws -> MailboxAutoSettings {
        let api = try requireAPI()
        var settings = settings
        settings.maxTurns = min(max(settings.maxTurns, MailboxAutoSettings.maxTurnsRange.lowerBound),
                                MailboxAutoSettings.maxTurnsRange.upperBound)
        do {
            let saved = try await api.saveAuto(settings, charlaID: charlaID)
            clearAutoFailure(charlaID)
            try setContextFolder(contextFolder, for: charlaID)
            await reload(charlaID)
            return saved
        } catch {
            handle(error, during: "auto settings")
            throw error
        }
    }

    /// `POST /api/charlas/:id/resume` (Reanudar).
    public func resume(_ charlaID: String) async throws {
        let api = try requireAPI()
        do {
            try await api.resume(charlaID: charlaID)
            clearAutoFailure(charlaID)
            runNotes[charlaID] = nil
            await reload(charlaID)
        } catch {
            handle(error, during: "resume")
            throw error
        }
    }

    /// `POST /api/charlas/:id/close` (only the author).
    public func close(_ charlaID: String, summary: String?) async throws {
        let api = try requireAPI()
        do {
            try await api.close(charlaID: charlaID, summary: summary)
            await reload(charlaID)
        } catch {
            handle(error, during: "close")
            throw error
        }
    }

    /// Cancels every responder run (Activity's Stop, quitting the app).
    public func cancelRuns() {
        scheduler.cancelAll()
        runningKeys = []
        runTokens = [:]
    }

    // MARK: Settings

    public func contextFolder(for charlaID: String) -> String? { settings?.contextFolder(for: charlaID) }

    /// Saves (or clears, with nil/blank) a charla's context folder. Only local.
    public func setContextFolder(_ path: String?, for charlaID: String) throws {
        guard configStore.config.mailbox != nil else { return }
        try configStore.update { $0.mailbox?.setContextFolder(path, for: charlaID) }
    }

    /// "Probar conexión": `GET /api/me` with these values (a nil/blank token = the saved one). Returns my name.
    public func testConnection(serverURL: String, token: String?) async -> Result<String, MailboxError> {
        guard let base = MailboxSettings.baseURL(serverURL) else {
            return .failure(MailboxError(code: .invalid, message: "La URL del buzón no es válida."))
        }
        guard let token = Self.nonBlank(token) ?? readToken() else {
            return .failure(MailboxError(code: .unauthorized, message: "Falta el token."))
        }
        do {
            return .success(try await makeAPI(base, token).me().name)
        } catch let error as MailboxError {
            return .failure(MailboxError(code: error.code, status: error.status, message: Redactor.redact(error.message, secrets: [token])))
        } catch {
            return .failure(MailboxError(code: .network, message: Redactor.redact(error.localizedDescription, secrets: [token])))
        }
    }

    /// Settings › Buzón's Save: the URL in the config, the token (if given; nil/blank keeps the saved one) in the
    /// Keychain. Starts over: forgets the list and polls again.
    public func saveSettings(serverURL: String, token: String?) throws {
        guard MailboxSettings.baseURL(serverURL) != nil else {
            throw MailboxError(code: .invalid, message: "La URL del buzón no es válida.")
        }
        if let token = Self.nonBlank(token) {
            try secrets.write(token, for: Self.tokenKey)
            cachedToken = token
            Redactor.register(token)
            hasToken = true
        }
        let url = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        try configStore.update { config in
            var settings = config.mailbox ?? MailboxSettings()
            settings.serverURL = url
            config.mailbox = settings
        }
        restart()
    }

    /// Clears the configuration and the token; the icon goes away.
    public func clearSettings() throws {
        stop()
        cancelRuns()
        try secrets.write(nil, for: Self.tokenKey)
        cachedToken = nil
        hasToken = false
        try configStore.update { $0.mailbox = nil }
        resetState()
        connection = .notConfigured
    }

    /// The token (`nil` without one). It's already in `Redactor`'s registered secrets once read or saved.
    public var tokenForRedaction: String? { cachedToken }

    // MARK: Private

    private func restart() {
        stop()
        cancelRuns()
        resetState()
        connection = isConfigured ? .connecting : .notConfigured
        start()
    }

    private func resetState() {
        generation += 1
        // A query of the old server/token in flight isn't joined by the next refresh.
        refreshing = nil
        failedAutoTurns = [:]
        charlas = []
        me = nil
        details = [:]
        detailErrors = [:]
        drafts = [:]
        runNotes = [:]
        proposalDraft = nil
        proposalError = nil
        consecutiveNetworkErrors = 0
        notifiedTurns = []
        seeded = false
        autoAttempted = [:]
    }

    private func readToken() -> String? {
        if let cachedToken { return cachedToken }
        guard hasToken else { return nil }
        do {
            cachedToken = Self.nonBlank(try secrets.read(Self.tokenKey))
            // In the app's secrets for the rest of the run (an old token stays: it can still be in an error in flight).
            Redactor.register(cachedToken)
        } catch {
            AppLog.write("Buzón: couldn't read the token from the Keychain: \(error.localizedDescription)")
        }
        return cachedToken
    }

    private func currentAPI() -> (any MailboxAPI)? {
        guard let base = settings?.baseURL, let token = readToken() else { return nil }
        return makeAPI(base, token)
    }

    private func requireAPI() throws -> any MailboxAPI {
        guard let api = currentAPI() else { throw MailboxError(code: .unauthorized, message: "El buzón no está configurado.") }
        return api
    }

    private func redact(_ text: String) -> String { Redactor.redact(text, secrets: [cachedToken].compactMap { $0 }) }

    private func store(_ detail: CharlaDetail) {
        details[detail.id] = detail
        // The detail is newer and marks the charla read.
        if let index = charlas.firstIndex(where: { $0.id == detail.id }) {
            charlas[index] = detail.summary
            charlas[index].unread = false
        }
    }

    /// After a write: the charla's detail (if it was loaded) and the list.
    private func reload(_ charlaID: String) async {
        if details[charlaID] != nil { await loadDetail(charlaID) }
        await refresh()
    }

    private func beginRun(_ key: String, token: UUID) {
        runTokens[key] = token
        runningKeys.insert(key)
    }

    /// Frees `key` if `token` still holds it; false if a newer run (or `cancelRuns`) took over.
    private func endRun(_ key: String, token: UUID) -> Bool {
        guard runTokens[key] == token else { return false }
        runTokens[key] = nil
        runningKeys.remove(key)
        return true
    }

    private func clearAutoFailure(_ charlaID: String) {
        failedAutoTurns[charlaID] = nil
        autoAttempted[charlaID] = nil
    }

    /// An auto run whose charla moved on before it posted (another turn, paused, closed, my auto off): not a failure.
    private struct AutoRunNoLongerNeeded: Error {}

    private func enqueueRun(charlaID: String, title: String, mode: MailboxResponderMode, instruction: String?) -> Bool {
        guard !scheduler.isActive(charlaID), runTokens[charlaID] == nil, let me, let api = currentAPI() else { return false }
        let responder: any MailboxResponding
        switch self.responder(cachedToken) {
        case .success(let value): responder = value
        case .failure(let error):
            runNotes[charlaID] = error.localizedDescription
            return false
        }
        let folder = Self.folderURL(contextFolder(for: charlaID))
        // The turn an auto run answers: if the charla moved past it while the run waited, it doesn't run.
        let triggerKey = mode == .auto ? autoAttempted[charlaID] : nil
        let outcome = JobOutcomeSlot<Result<(CharlaDetail, MailboxResponderOutcome), Error>>()
        let token = UUID()
        let accepted = scheduler.enqueue(charlaID, activity: .mailbox(title), onStart: {}, work: {
            do {
                let detail = try await api.charla(id: charlaID)
                if mode == .auto, !detail.summary.wantsAutoReply || detail.summary.turnKey != triggerKey {
                    outcome.value = .failure(AutoRunNoLongerNeeded())
                    return
                }
                let request = MailboxResponderRequest(detail: detail, me: me, mode: mode, instruction: instruction, contextFolder: folder)
                outcome.value = .success((detail, try await responder.respond(request, api: api)))
            } catch {
                outcome.value = .failure(error)
            }
        }, onComplete: { [weak self] _ in
            guard let self, self.endRun(charlaID, token: token) else { return }
            self.finishRun(charlaID, mode: mode, triggerKey: triggerKey, outcome.value)
        }, onCancelledEnd: { [weak self] _ in
            _ = self?.endRun(charlaID, token: token)
        })
        if accepted {
            beginRun(charlaID, token: token)
            runNotes[charlaID] = nil
        }
        return accepted
    }

    /// An auto run that failed: noted on the charla, and counted in the badge (notified once) while it's on that turn.
    private func noteAutoFailure(_ charlaID: String, triggerKey: String?, note: String) {
        runNotes[charlaID] = note
        if let triggerKey {
            failedAutoTurns[charlaID] = triggerKey
            if seeded { planNotifications() }
        }
    }

    private func finishRun(_ charlaID: String, mode: MailboxResponderMode, triggerKey: String?,
                           _ result: Result<(CharlaDetail, MailboxResponderOutcome), Error>?) {
        switch result {
        case .success((let detail, .draft(let draft)))?:
            store(detail)
            drafts[charlaID] = draft
        case .success((_, .posted))?:
            Task { await reload(charlaID) }
        case .failure(is AutoRunNoLongerNeeded)?:
            AppLog.write("Buzón: skipped the automatic turn for \(charlaID): the charla moved on")
            // The list may already show the new turn: it gets its own run.
            triggerAutoReplies()
        case .failure(let deferred as MailboxPostDeferred)? where mode == .auto:
            repost(deferred.turno, charlaID: charlaID, turnKey: triggerKey)
        case .failure(let error)?:
            if error is CancellationError { return }
            let message = redact(error.localizedDescription)
            if let mailbox = error as? MailboxError, mailbox.isStaleTurn {
                // The charla moved past the turn Claude answered: dropped quietly.
                AppLog.write("Buzón: the server dropped the automatic turn in \(charlaID): \(mailbox.code.rawValue)")
                Task { await reload(charlaID) }
            } else if let mailbox = error as? MailboxError, mailbox.isAutoRejection, mode == .auto {
                // A 409 isn't retried: it's logged and shown on the charla.
                AppLog.write("Buzón: the server refused the automatic turn in \(charlaID): \(mailbox.code.rawValue)")
                noteAutoFailure(charlaID, triggerKey: triggerKey, note: "No se publicó: \(message)")
                Task { await reload(charlaID) }
            } else if mode == .auto {
                AppLog.write("Buzón: the auto run in \(charlaID) failed: \(message)")
                noteAutoFailure(charlaID, triggerKey: triggerKey, note: Self.autoFailedText + " (\(message))")
                if let mailbox = error as? MailboxError { handle(mailbox, during: "responder") }
            } else {
                runNotes[charlaID] = message
                AppLog.write("Buzón: the \(mode.rawValue) run in \(charlaID) failed: \(message)")
                if let mailbox = error as? MailboxError { handle(mailbox, during: "responder") }
            }
        case nil:
            break
        }
    }

    /// After a `too_soon`: waits and posts the same turn again (with its `after_turno_id`), while the charla is still
    /// on the turn it answered, still my turn with my auto on and not paused; otherwise the turn is dropped. Other
    /// 409s are never retried.
    private func repost(_ turno: MailboxNewTurno, charlaID: String, turnKey: String?) {
        let generation = self.generation
        let sleep = self.sleep
        let token = UUID()
        beginRun(charlaID, token: token)
        Task { [weak self] in
            var lastError = MailboxError(code: .tooSoon, status: 409)
            for _ in 0..<Self.maxReposts {
                do { try await sleep(Self.tooSoonWait) } catch {
                    _ = self?.endRun(charlaID, token: token)
                    return
                }
                guard let self, generation == self.generation, self.runTokens[charlaID] == token else { return }
                await self.refresh()
                guard generation == self.generation, self.runTokens[charlaID] == token, let api = self.currentAPI(),
                      let charla = self.charlas.first(where: { $0.id == charlaID }),
                      charla.turnKey == turnKey, charla.wantsAutoReply else {
                    _ = self.endRun(charlaID, token: token)
                    AppLog.write("Buzón: dropped the automatic turn for \(charlaID): the charla changed while waiting")
                    // A new turn may want its own auto run now that the charla is free.
                    if generation == self.generation { self.triggerAutoReplies() }
                    return
                }
                do {
                    _ = try await api.postTurno(turno, charlaID: charlaID)
                    _ = self.endRun(charlaID, token: token)
                    self.runNotes[charlaID] = nil
                    await self.reload(charlaID)
                    return
                } catch let error as MailboxError where error.code == .tooSoon {
                    lastError = error
                } catch let error as MailboxError where error.isStaleTurn {
                    _ = self.endRun(charlaID, token: token)
                    AppLog.write("Buzón: the server dropped the automatic turn in \(charlaID): \(error.code.rawValue)")
                    return
                } catch {
                    _ = self.endRun(charlaID, token: token)
                    self.noteAutoFailure(charlaID, triggerKey: turnKey,
                                         note: "No se publicó: \(self.redact(error.localizedDescription))")
                    self.handle(error, during: "repost")
                    return
                }
            }
            guard let self, self.endRun(charlaID, token: token) else { return }
            self.noteAutoFailure(charlaID, triggerKey: turnKey, note: "No se publicó: \(self.redact(lastError.localizedDescription))")
        }
    }

    static func folderURL(_ path: String?) -> URL? {
        guard let path = nonBlank(path) else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    private static func nonBlank(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
