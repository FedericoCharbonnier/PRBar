import Foundation
import PRBarCore

/// The store's side of `prbar mailbox` (spec 2026-12-04-prbar-buzon-cli): a real `MailboxStore` with a fake server.
private struct NoopResponder: MailboxResponding {
    func respond(_ request: MailboxResponderRequest, api: any MailboxAPI) async throws -> MailboxResponderOutcome {
        .draft(MailboxTurnDraft(kind: .message, text: "x"))
    }
    func proposal(_ request: MailboxProposalRequest) async throws -> MailboxProposal { MailboxProposal(objective: "O", openQuestions: ["Q"]) }
}

private func charla(_ id: String, status: CharlaStatus, auto: Bool = false, maxTurns: Int = 10,
                    paused: MailboxPauseReason? = nil) -> CharlaSummary {
    CharlaSummary(id: id, title: "Charla \(id)", author: "fede", participants: ["fede", "ale", "mati"], status: status,
                  unread: id == "a", pausedReason: paused,
                  lastTurn: MailboxLastTurn(author: "fede", kind: .proposal, auto: false, preview: "Propuesta", createdAt: "2026-12-04T09:00:00Z"),
                  myAuto: MailboxMyAuto(enabled: auto, maxTurns: maxTurns), updatedAt: "2026-12-04T10:00:00Z")
}

private struct Setup {
    let store: MailboxStore
    let api: FakeMailboxAPI
    let secrets: FakeSecrets
}

@MainActor
private func setup(configured: Bool = true, claude: Bool = true) throws -> Setup {
    let dir = try temporaryDirectory()
    let configStore = ConfigStore(fileURL: dir.appendingPathComponent("config.json"))
    if configured { try configStore.update { $0.mailbox = MailboxSettings(serverURL: "https://buzon.example.com") } }
    let secrets = FakeSecrets(configured ? [MailboxStore.tokenKey: "tok-secret-1"] : [:])
    let api = FakeMailboxAPI()
    api.listFallback = .success([
        charla("a", status: .yourTurn),
        charla("b", status: .waiting, auto: true, maxTurns: 6),
        charla("c", status: .closed),
        charla("d", status: .paused, paused: .objection),
    ])
    let store = MailboxStore(configStore: configStore, secrets: secrets, makeAPI: { _, _ in api },
                             responder: { _ in claude ? .success(NoopResponder()) : .failure(PRBarError.toolNotFound("claude")) },
                             notify: { _ in }, sleep: { _ in try await Task.sleep(nanoseconds: 60_000_000_000) })
    return Setup(store: store, api: api, secrets: secrets)
}

@MainActor
private func expectCode(_ code: CommandFailure.Code, _ body: () async throws -> Void) async throws {
    let thrown = try await failure(body)
    try expectEqual(thrown.code, code)
}

/// Runs `body` and returns the `CommandFailure` it threw.
@MainActor
private func failure(_ body: () async throws -> Void) async throws -> CommandFailure {
    do {
        try await body()
    } catch let failure as CommandFailure {
        return failure
    }
    throw TestFailure(description: "no falló")
}

enum MailboxCommandsTests {
    static let cases: [TestCase] = [
        TestCase("mailbox commands: sin configuración → exit 6 (salvo url y token)") { @MainActor in
            let s = try setup(configured: false)
            let info = s.store.mailboxShow()
            try expectEqual(info, MailboxInfo(serverURL: nil, hasToken: false, configured: false, connection: .notConfigured))
            for body: () async throws -> Void in [{ _ = try await s.store.mailboxList(filter: nil) },
                                                  { _ = try await s.store.mailboxCheck() },
                                                  { try s.store.mailboxClear() },
                                                  { _ = try await s.store.mailboxResume(id: "a") },
                                                  { _ = try await s.store.mailboxAuto(id: "a", enabled: true, maxTurns: nil, pauses: nil) }] {
                try await expectCode(.invalidState, body)
            }
            try expectEqual(s.api.listCalls, 0)
        },
        TestCase("mailbox commands: url valida y guarda; token se guarda en el Keychain y se prueba") { @MainActor in
            let s = try setup(configured: false)
            try await expectCode(.invalidUsage) { _ = try s.store.mailboxSetURL(url: "buzon.example.com") }
            let saved = try s.store.mailboxSetURL(url: "https://buzon.example.com/ ")
            try expectEqual(saved.serverURL, "https://buzon.example.com/")
            try expect(!saved.hasToken && !saved.configured)
            let check = try await s.store.mailboxTokenSet(token: " tok-new-1\n")
            try expectEqual(check, MailboxCheckInfo(user: "ale", serverURL: "https://buzon.example.com/"))
            try expectEqual(s.secrets.peek(MailboxStore.tokenKey), "tok-new-1")
            try expect(s.store.isConfigured)
            try await expectCode(.invalidUsage) { _ = try await s.store.mailboxTokenSet(token: "  ") }
            // A rejected token stays saved; the error says so.
            s.api.meResult = .failure(MailboxError(code: .unauthorized, status: 401))
            let rejected = try await failure { _ = try await s.store.mailboxTokenSet(token: "tok-bad-2") }
            try expectEqual(rejected.code, .invalidState)
            try expect(rejected.message.hasPrefix("Token saved, but the test failed:"), rejected.message)
            try expectEqual(s.secrets.peek(MailboxStore.tokenKey), "tok-bad-2")
        },
        TestCase("mailbox commands: token sin URL usa el server por defecto") { @MainActor in
            let s = try setup(configured: false)
            let check = try await s.store.mailboxTokenSet(token: "tok-default")
            try expectEqual(check.serverURL, MailboxSettings.defaultServerURL)
        },
        TestCase("mailbox commands: check, show y errores del server sin el token") { @MainActor in
            let s = try setup()
            let checked = try await s.store.mailboxCheck()
            try expectEqual(checked.user, "ale")
            s.api.meResult = .failure(MailboxError(code: .network, message: "timeout talking with tok-secret-1"))
            let offline = try await failure { _ = try await s.store.mailboxCheck() }
            try expectEqual(offline.code, .failed)
            try expect(offline.message.contains("Can’t reach the Buzón") && !offline.message.contains("tok-secret-1"), offline.message)
            s.api.meResult = .success(MailboxUser(name: "ale"))
            _ = try await s.store.mailboxList(filter: nil)
            let info = s.store.mailboxShow()
            try expectEqual(info.connection, .connected)
            try expectEqual(info.user, "ale")
            try expectEqual(info.waiting, 2)   // a (my turn, auto off) and d (paused)
            try expect(info.configured && info.hasToken)
        },
        TestCase("mailbox commands: list como el popover (Abiertas, Te esperan, Cerradas) con el chip") { @MainActor in
            let s = try setup()
            let open = try await s.store.mailboxList(filter: nil)
            try expectEqual(open.map(\.id), ["a", "b", "d"])
            try expectEqual(open.map(\.chip), [.reply, .auto, .paused])
            try expectEqual(open[0].others, ["fede", "mati"])
            try expect(open[0].unread && open[0].waitingOnMe && !open[1].waitingOnMe)
            try expectEqual(open[1].autoMaxTurns, 6)
            try expectEqual(open[2].pausedReason, "objection")
            try expectEqual(open[0].lastTurn?.kind, "proposal")
            try expect(open[0].updatedAt != nil)
            let waiting = try await s.store.mailboxList(filter: .waiting)
            try expectEqual(waiting.map(\.id), ["a", "d"])
            let closed = try await s.store.mailboxList(filter: .closed)
            try expectEqual(closed.map(\.id), ["c"])
            try expectEqual(s.api.listCalls, 3)   // a query each time, like opening the popover
        },
        TestCase("mailbox commands: list sin conexión o con el token rechazado falla") { @MainActor in
            let s = try setup()
            s.api.listFallback = .failure(MailboxError(code: .network, message: "offline"))
            try await expectCode(.failed) { _ = try await s.store.mailboxList(filter: nil) }
            s.api.listFallback = .failure(MailboxError(code: .unauthorized, status: 401))
            let rejected = try await failure { _ = try await s.store.mailboxList(filter: nil) }
            try expectEqual(rejected.code, .invalidState)
            try expectEqual(rejected.message, MailboxStore.rejectedTokenMessage)
            // After a 401 it doesn't query again until the token changes.
            let calls = s.api.listCalls
            _ = try await failure { _ = try await s.store.mailboxList(filter: nil) }
            try expectEqual(s.api.listCalls, calls)
        },
        TestCase("mailbox commands: open pide la charla al popover; un id desconocido → exit 5") { @MainActor in
            let s = try setup()
            let opened = try await s.store.mailboxOpen(id: "b") { false }
            try expectEqual(opened.charla.id, "b")
            try expect(!opened.shown)
            try expectEqual(s.store.openRequest, "b")
            try await expectCode(.notFound) { _ = try await s.store.mailboxOpen(id: "zz") { true } }
        },
        TestCase("mailbox commands: auto cambia solo lo que se pasa") { @MainActor in
            let s = try setup()
            // --pause given: no detail needed; the maximum stays the list's.
            let exact = try await s.store.mailboxAuto(id: "b", enabled: true, maxTurns: nil, pauses: [.unsure])
            try expectEqual(exact, CharlaAutoInfo(id: "b", title: "Charla b", enabled: true, maxTurns: 6, pauses: [.unsure], contextFolder: nil))
            try expectEqual(s.api.savedAuto.last?.0, MailboxAutoSettings(enabled: true, maxTurns: 6, pauseOnObjection: false,
                                                                            pauseOnCloseProposal: false, pauseOnUnsure: true))
            try expectEqual(s.api.detailCalls, [])
            // Without --pause: my current pauses from the detail.
            s.api.details["a"] = CharlaDetail(summary: charla("a", status: .yourTurn), turnos: [], autoSettings: [
                MailboxParticipantAuto(user: "ale", settings: MailboxAutoSettings(enabled: false, maxTurns: 4, pauseOnObjection: false,
                                                                                  pauseOnCloseProposal: true, pauseOnUnsure: false)),
            ])
            let kept = try await s.store.mailboxAuto(id: "a", enabled: true, maxTurns: 12, pauses: nil)
            try expectEqual(kept.maxTurns, 12)
            try expectEqual(kept.pauses, [.close])
            // Read once for my settings (then saveAuto reloads the loaded detail, like the UI).
            try expectEqual(s.api.detailCalls.first, "a")
            let off = try await s.store.mailboxAuto(id: "a", enabled: false, maxTurns: nil, pauses: [])
            try expect(!off.enabled && off.pauses.isEmpty)
            try expectEqual(off.maxTurns, 10)
        },
        TestCase("mailbox commands: auto rechaza (id, cerrada, --max, sin claude)") { @MainActor in
            let s = try setup()
            try await expectCode(.notFound) { _ = try await s.store.mailboxAuto(id: "zz", enabled: true, maxTurns: nil, pauses: []) }
            try await expectCode(.invalidState) { _ = try await s.store.mailboxAuto(id: "c", enabled: true, maxTurns: nil, pauses: []) }
            try await expectCode(.invalidUsage) { _ = try await s.store.mailboxAuto(id: "a", enabled: true, maxTurns: 21, pauses: []) }
            // The detail isn't on the server.
            try await expectCode(.notFound) { _ = try await s.store.mailboxAuto(id: "a", enabled: true, maxTurns: nil, pauses: nil) }
            let noClaude = try setup(claude: false)
            let refused = try await failure { _ = try await noClaude.store.mailboxAuto(id: "a", enabled: true, maxTurns: nil, pauses: []) }
            try expectEqual(refused.code, .invalidState)
            // Turning it off still works without claude.
            _ = try await noClaude.store.mailboxAuto(id: "b", enabled: false, maxTurns: nil, pauses: [])
            try expectEqual(s.api.savedAuto.count, 0)
        },
        TestCase("mailbox commands: resume solo una pausada") { @MainActor in
            let s = try setup()
            try await expectCode(.invalidState) { _ = try await s.store.mailboxResume(id: "a") }
            try await expectCode(.notFound) { _ = try await s.store.mailboxResume(id: "zz") }
            let resumed = try await s.store.mailboxResume(id: "d")
            try expectEqual(resumed.id, "d")
            try expectEqual(s.api.resumed, ["d"])
        },
        TestCase("mailbox commands: folder guarda una carpeta que existe y --clear la quita") { @MainActor in
            let s = try setup()
            let dir = try temporaryDirectory()
            try await expectCode(.invalidUsage) { _ = try await s.store.mailboxFolder(id: "a", path: dir.path + "/nope") }
            let file = dir.appendingPathComponent("file.txt")
            try Data().write(to: file)
            try await expectCode(.invalidUsage) { _ = try await s.store.mailboxFolder(id: "a", path: file.path) }
            try await expectCode(.notFound) { _ = try await s.store.mailboxFolder(id: "zz", path: dir.path) }
            let saved = try await s.store.mailboxFolder(id: "a", path: dir.path)
            try expectEqual(saved, MailboxFolderInfo(id: "a", contextFolder: dir.path))
            try expectEqual(s.store.contextFolder(for: "a"), dir.path)
            let listed = try await s.store.mailboxList(filter: nil)
            try expectEqual(listed.first?.contextFolder, dir.path)
            let cleared = try await s.store.mailboxFolder(id: "a", path: nil)
            try expectEqual(cleared.contextFolder, nil)
        },
        TestCase("mailbox commands: clear borra URL, token y carpetas") { @MainActor in
            let s = try setup()
            try s.store.mailboxClear()
            try expect(!s.store.isConfigured)
            try expectEqual(s.store.settings, nil)
            try expectEqual(s.secrets.peek(MailboxStore.tokenKey), nil)
            try await expectCode(.invalidState) { try s.store.mailboxClear() }
        },
        TestCase("mailbox commands: errores del server → códigos") { @MainActor in
            let s = try setup()
            try expectEqual(s.store.commandFailure(MailboxError(code: .unauthorized, status: 401)).code, .invalidState)
            try expectEqual(s.store.commandFailure(MailboxError(code: .notFound, status: 404), charla: "c-1"),
                            CommandFailure(.notFound, "No charla “c-1” on the Buzón."))
            try expectEqual(s.store.commandFailure(MailboxError(code: .closed, status: 409)).code, .invalidState)
            try expectEqual(s.store.commandFailure(MailboxError(code: .forbidden, status: 403, message: "solo el autor")),
                            CommandFailure(.invalidState, "The Buzón doesn’t let you do that: solo el autor"))
            try expectEqual(s.store.commandFailure(MailboxError(code: .invalid, status: 400)).code, .invalidUsage)
            try expectEqual(s.store.commandFailure(MailboxError(code: .limit, status: 409)).code, .invalidState)
            try expectEqual(s.store.commandFailure(MailboxError(code: .network)).code, .failed)
        },
    ]
}
