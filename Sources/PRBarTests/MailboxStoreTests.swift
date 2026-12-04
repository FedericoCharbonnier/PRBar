import Foundation
import PRBarCore

private func summary(_ id: String, status: CharlaStatus, auto: Bool = false, paused: MailboxPauseReason? = nil,
                     lastAuthor: String = "fede", lastAt: String = "t1") -> CharlaSummary {
    CharlaSummary(id: id, title: "Charla \(id)", author: "fede", participants: ["fede", "ale"], status: status,
                  pausedReason: paused,
                  lastTurn: MailboxLastTurn(author: lastAuthor, kind: .reply, auto: false, preview: "Hola", createdAt: lastAt),
                  myAuto: MailboxMyAuto(enabled: auto, maxTurns: 10))
}

/// A responder whose runs are recorded and, with `gate`, wait until it's opened.
private final class FakeResponder: MailboxResponding, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [MailboxResponderRequest] = []
    var requests: [MailboxResponderRequest] { lock.withLock { _requests } }
    private var _concurrent = 0
    private(set) var maxConcurrent = 0
    var gated = false
    private var opened = false
    var result: (MailboxResponderRequest, any MailboxAPI) async throws -> MailboxResponderOutcome = { request, api in
        .draft(MailboxTurnDraft(kind: .message, text: "Borrador \(request.detail.id)"))
    }
    var proposalResult: Result<MailboxProposal, Error> = .success(MailboxProposal(objective: "O", openQuestions: ["Q"]))

    func open() { lock.withLock { opened = true } }

    func respond(_ request: MailboxResponderRequest, api: any MailboxAPI) async throws -> MailboxResponderOutcome {
        lock.withLock {
            _requests.append(request)
            _concurrent += 1
            maxConcurrent = max(maxConcurrent, _concurrent)
        }
        defer { lock.withLock { _concurrent -= 1 } }
        while gated && !lock.withLock({ opened }) { try await Task.sleep(nanoseconds: 1_000_000) }
        return try await result(request, api)
    }

    func proposal(_ request: MailboxProposalRequest) async throws -> MailboxProposal { try proposalResult.get() }
}

private struct Harness {
    let store: MailboxStore
    let api: FakeMailboxAPI
    let responder: FakeResponder
    let notified: Box<[PlannedNotification]>
    let secrets: FakeSecrets
}

@MainActor
private func harness(configured: Bool = true, claude: Bool = true, sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in
    try await Task.sleep(nanoseconds: 60_000_000_000)
}) throws -> Harness {
    let dir = try temporaryDirectory()
    let configStore = ConfigStore(fileURL: dir.appendingPathComponent("config.json"))
    if configured { try configStore.update { $0.mailbox = MailboxSettings(serverURL: "https://buzon.example.com") } }
    let secrets = FakeSecrets(configured ? [MailboxStore.tokenKey: "tok-1"] : [:])
    let api = FakeMailboxAPI()
    let responder = FakeResponder()
    let notified = Box<[PlannedNotification]>([])
    let store = MailboxStore(configStore: configStore, secrets: secrets, makeAPI: { _, _ in api },
                             responder: { _ in claude ? .success(responder) : .failure(PRBarError.toolNotFound("claude")) },
                             notify: { notified.value += $0 }, sleep: sleep)
    return Harness(store: store, api: api, responder: responder, notified: notified, secrets: secrets)
}

/// Waits (up to 2 s) until `condition` holds.
@MainActor
private func mailboxWait(_ condition: @MainActor () -> Bool, _ message: String = "") async throws {
    for _ in 0..<2000 {
        if condition() { return }
        try await Task.sleep(nanoseconds: 1_000_000)
    }
    throw TestFailure(description: "timed out waiting. \(message)")
}

enum MailboxStoreTests {
    static let cases: [TestCase] = [
        TestCase("mailbox store: badgeCount = abiertas pausadas o en mi turno con mi auto apagado") { @MainActor in
            let h = try harness()
            h.api.listFallback = .success([
                summary("a", status: .paused, paused: .objection),
                summary("b", status: .yourTurn, auto: false),
                summary("c", status: .yourTurn, auto: true),
                summary("d", status: .waiting),
                summary("e", status: .closed),
                summary("f", status: .paused, auto: true, paused: .limit),
            ])
            await h.store.refresh()
            try expectEqual(h.store.badgeCount, 3)
            try expectEqual(h.store.me, "ale")
            try expectEqual(h.store.connection, .connected)
        },
        TestCase("mailbox store: sin configuración no consulta ni muestra ícono") { @MainActor in
            let h = try harness(configured: false)
            try expect(!h.store.isConfigured)
            try expectEqual(h.store.connection, .notConfigured)
            h.store.start()
            try expect(!h.store.isPolling)
            await h.store.refresh()
            try expectEqual(h.api.listCalls, 0)
        },
        TestCase("mailbox store: notifica una vez por charla y por turno; la primera consulta no notifica") { @MainActor in
            let h = try harness()
            h.api.listResults = [
                .success([summary("a", status: .yourTurn, lastAt: "t1")]),
                .success([summary("a", status: .yourTurn, lastAt: "t1"), summary("b", status: .paused, paused: .limit)]),
                .success([summary("a", status: .yourTurn, lastAt: "t1"), summary("b", status: .paused, paused: .limit)]),
                .success([summary("a", status: .yourTurn, lastAuthor: "ale", lastAt: "t2"), summary("b", status: .waiting)]),
                .success([summary("a", status: .yourTurn, lastAt: "t3")]),
            ]
            await h.store.refresh()
            try expectEqual(h.notified.value.count, 0)
            await h.store.refresh()
            try expectEqual(h.notified.value.map(\.mailboxCharlaID), ["b"])
            try expectEqual(h.notified.value[0].kind, .mailbox)
            try expect(h.notified.value[0].body.contains("límite alcanzado"), h.notified.value[0].body)
            await h.store.refresh()
            try expectEqual(h.notified.value.count, 1)
            await h.store.refresh()
            try expectEqual(h.notified.value.count, 2)
            await h.store.refresh()
            try expectEqual(h.notified.value.map(\.mailboxCharlaID), ["b", "a", "a"])
            try expectEqual(NotificationRoute.target(userInfo: NotificationRoute.userInfo(h.notified.value[2])), .mailbox(charlaID: "a"))
        },
        TestCase("mailbox store: con las notificaciones apagadas no notifica") { @MainActor in
            let dir = try temporaryDirectory()
            let configStore = ConfigStore(fileURL: dir.appendingPathComponent("config.json"))
            try configStore.update {
                $0.mailbox = MailboxSettings()
                $0.notifications.enabled = false
            }
            let api = FakeMailboxAPI()
            api.listResults = [.success([]), .success([summary("a", status: .paused, paused: .unsure)])]
            let notified = Box(0)
            let store = MailboxStore(configStore: configStore, secrets: FakeSecrets([MailboxStore.tokenKey: "t"]), makeAPI: { _, _ in api },
                                     responder: { _ in .failure(PRBarError.toolNotFound("claude")) }, notify: { notified.value += $0.count })
            await store.refresh()
            await store.refresh()
            try expectEqual(notified.value, 0)
            try expectEqual(store.badgeCount, 1)
        },
        TestCase("mailbox store: backoff a 2 min tras 3 errores de red; un éxito vuelve a 30 s; conserva la lista") { @MainActor in
            let h = try harness()
            let offline = MailboxError(code: .network, message: "offline")
            h.api.listResults = [.success([summary("a", status: .waiting)]), .failure(offline), .failure(offline), .failure(offline), .success([])]
            await h.store.refresh()
            try expectEqual(h.store.currentPollInterval, 30)
            await h.store.refresh()
            await h.store.refresh()
            try expectEqual(h.store.currentPollInterval, 30)
            try expectEqual(h.store.charlas.map(\.id), ["a"])
            guard case .offline = h.store.connection else { throw TestFailure(description: "expected offline") }
            await h.store.refresh()
            try expectEqual(h.store.consecutiveNetworkErrors, 3)
            try expectEqual(h.store.currentPollInterval, 120)
            await h.store.refresh()
            try expectEqual(h.store.currentPollInterval, 30)
            try expectEqual(h.store.connection, .connected)
        },
        TestCase("mailbox store: el loop espera el intervalo vigente") { @MainActor in
            let intervals = Box<[TimeInterval]>([])
            let h = try harness(sleep: { interval in
                await MainActor.run { intervals.value.append(interval) }
                try await Task.sleep(nanoseconds: 1_000_000)
            })
            h.api.listFallback = .failure(MailboxError(code: .network))
            h.store.start()
            try await mailboxWait({ intervals.value.count >= 4 })
            h.store.stop()
            try expectEqual(Array(intervals.value.prefix(4)), [30, 30, 120, 120])
        },
        TestCase("mailbox store: 401 detiene la consulta y queda en token inválido; guardar un token nuevo reanuda") { @MainActor in
            let h = try harness(sleep: { _ in try await Task.sleep(nanoseconds: 1_000_000) })
            h.api.listResults = [.failure(MailboxError(code: .unauthorized, status: 401))]
            h.store.start()
            try await mailboxWait({ !h.store.isPolling })
            try expectEqual(h.store.connection, .invalidToken)
            try expectEqual(h.api.listCalls, 1)
            h.store.popoverOpened()
            try await Task.sleep(nanoseconds: 20_000_000)
            try expectEqual(h.api.listCalls, 1)
            h.api.listFallback = .success([])
            try h.store.saveSettings(serverURL: "https://buzon.example.com", token: "tok-2")
            try expectEqual(h.secrets.peek(MailboxStore.tokenKey), "tok-2")
            try expect(h.store.isPolling)
            try await mailboxWait({ h.store.connection == .connected })
            h.store.stop()
        },
        TestCase("mailbox store: disparo automático solo cuando corresponde") { @MainActor in
            let h = try harness()
            h.responder.result = { _, _ in .posted(MailboxPostedTurno(turnoID: 5)) }
            for id in ["a", "b", "c", "d", "e"] { h.api.details[id] = mailboxDetail(id: id) }
            h.api.listFallback = .success([
                summary("a", status: .yourTurn, auto: true),
                summary("b", status: .yourTurn, auto: false),
                summary("c", status: .paused, auto: true, paused: .objection),
                summary("d", status: .waiting, auto: true),
                summary("e", status: .closed, auto: true),
            ])
            await h.store.refresh()
            try await mailboxWait({ h.store.runningKeys.isEmpty && h.responder.requests.count == 1 })
            try expectEqual(h.responder.requests.map(\.mode), [.auto])
            try expectEqual(h.api.detailCalls.first, "a")
        },
        TestCase("mailbox store: nunca dos corridas para la misma charla, ni dos automáticas para el mismo turno") { @MainActor in
            let h = try harness()
            h.responder.gated = true
            h.responder.result = { _, _ in throw MailboxError(code: .limit, status: 409) }
            h.api.details["a"] = mailboxDetail(id: "a")
            h.api.details["b"] = mailboxDetail(id: "b")
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true), summary("b", status: .yourTurn, auto: true)])
            await h.store.refresh()
            await h.store.refresh()
            try expect(!h.store.draft(for: "a", instruction: "x"), "a already has a run")
            try await mailboxWait({ h.responder.requests.count == 1 })
            try expectEqual(h.store.runningKeys, ["a", "b"])
            h.responder.open()
            try await mailboxWait({ h.store.runningKeys.isEmpty })
            try expectEqual(h.responder.requests.map(\.detail.id).count, 2)
            try expectEqual(h.responder.maxConcurrent, 1)
            try expect(h.store.runNotes["a"]?.contains("No se publicó") == true, h.store.runNotes["a"] ?? "nil")
            // The same turn again: the 409 isn't retried.
            await h.store.refresh()
            try await Task.sleep(nanoseconds: 20_000_000)
            try expectEqual(h.responder.requests.count, 2)
            // A new turn: a new run.
            h.responder.result = { _, _ in .posted(MailboxPostedTurno(turnoID: 6)) }
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true, lastAt: "t9")])
            await h.store.refresh()
            try await mailboxWait({ h.responder.requests.count == 3 && h.store.runningKeys.isEmpty })
        },
        TestCase("mailbox store: too_soon vuelve a publicar el mismo turno tras la espera, sin otra corrida") { @MainActor in
            let waits = Box<[TimeInterval]>([])
            let h = try harness(sleep: { interval in
                await MainActor.run { waits.value.append(interval) }
                try await Task.sleep(nanoseconds: 1_000_000)
            })
            let turno = MailboxNewTurno.message("Ok", auto: true)
            h.responder.result = { _, _ in throw MailboxPostDeferred(turno: turno, error: MailboxError(code: .tooSoon, status: 409)) }
            h.api.details["a"] = mailboxDetail(id: "a")
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true, lastAuthor: "fede", lastAt: "t1")])
            await h.store.refresh()
            try await mailboxWait({ h.api.posted.count == 1 && h.store.runningKeys.isEmpty })
            try expectEqual(h.api.posted[0].0, turno)
            try expectEqual(h.api.posted[0].1, "a")
            try expectEqual(h.responder.requests.count, 1)
            try expectEqual(waits.value, [MailboxStore.tooSoonWait])
            try expectEqual(h.store.runNotes["a"], nil)
        },
        TestCase("mailbox store: too_soon se descarta si llegó otro turno (o se pausó) mientras esperaba; a lo sumo 2 reintentos") { @MainActor in
            let h = try harness(sleep: { _ in try await Task.sleep(nanoseconds: 1_000_000) })
            let turno = MailboxNewTurno.message("Ok", auto: true)
            let first = Box(true)
            h.responder.result = { _, _ in
                // The first run is refused; the run for the new turn posts on its own (not through the fake API).
                if first.value { first.value = false; throw MailboxPostDeferred(turno: turno, error: MailboxError(code: .tooSoon, status: 409)) }
                return .posted(MailboxPostedTurno(turnoID: 2))
            }
            h.api.details["a"] = mailboxDetail(id: "a")
            h.api.listResults = [.success([summary("a", status: .yourTurn, auto: true, lastAt: "t1")])]
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true, lastAuthor: "sol", lastAt: "t2")])
            await h.store.refresh()
            try await mailboxWait({ h.responder.requests.count == 2 && h.store.runningKeys.isEmpty })
            try expectEqual(h.api.posted.count, 0)

            let p = try harness(sleep: { _ in try await Task.sleep(nanoseconds: 1_000_000) })
            p.responder.result = { _, _ in throw MailboxPostDeferred(turno: turno, error: MailboxError(code: .tooSoon, status: 409)) }
            p.api.details["a"] = mailboxDetail(id: "a")
            p.api.listResults = [.success([summary("a", status: .yourTurn, auto: true, lastAt: "t1")])]
            p.api.listFallback = .success([summary("a", status: .paused, auto: true, paused: .unsure, lastAt: "t1")])
            await p.store.refresh()
            try await mailboxWait({ p.responder.requests.count == 1 && p.store.runningKeys.isEmpty })
            try await Task.sleep(nanoseconds: 20_000_000)
            try expectEqual(p.api.posted.count, 0)

            let r = try harness(sleep: { _ in try await Task.sleep(nanoseconds: 1_000_000) })
            r.responder.result = { _, _ in throw MailboxPostDeferred(turno: turno, error: MailboxError(code: .tooSoon, status: 409)) }
            r.api.postResult = .failure(MailboxError(code: .tooSoon, status: 409))
            r.api.details["a"] = mailboxDetail(id: "a")
            r.api.listFallback = .success([summary("a", status: .yourTurn, auto: true, lastAt: "t1")])
            await r.store.refresh()
            try await mailboxWait({ r.store.runNotes["a"] != nil && r.store.runningKeys.isEmpty })
            try expectEqual(r.api.posted.count, MailboxStore.maxReposts)
            try expectEqual(r.responder.requests.count, 1)
        },
        TestCase("mailbox store: una corrida en cola no corre si la charla ya no está en ese turno") { @MainActor in
            let h = try harness()
            h.responder.gated = true
            h.responder.result = { _, _ in .posted(MailboxPostedTurno(turnoID: 5)) }
            for id in ["a", "b", "c"] { h.api.details[id] = mailboxDetail(id: id) }
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true), summary("b", status: .yourTurn, auto: true),
                                           summary("c", status: .yourTurn, auto: true)])
            await h.store.refresh()
            try await mailboxWait({ h.responder.requests.count == 1 })
            // Meanwhile b was answered by hand (now waiting) and c got a new turn.
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true), summary("b", status: .waiting, auto: true),
                                           summary("c", status: .yourTurn, auto: true, lastAuthor: "sol", lastAt: "t2")])
            await h.store.refresh()
            h.responder.open()
            try await mailboxWait({ h.store.runningKeys.isEmpty && h.responder.requests.count >= 2 })
            try await Task.sleep(nanoseconds: 20_000_000)
            try await mailboxWait({ h.store.runningKeys.isEmpty })
            // a ran; b never ran; c's stale run was skipped and the new turn got its own run.
            try expectEqual(h.responder.requests.map(\.detail.id).sorted(), ["a", "c"])
            try expectEqual(h.store.runNotes, [:])
            try expectEqual(h.store.failedAutoTurns, [:])
        },
        TestCase("mailbox store: stale y not_your_turn se descartan en silencio") { @MainActor in
            for code in [MailboxErrorCode.stale, .notYourTurn] {
                let h = try harness()
                h.responder.result = { _, _ in throw MailboxError(code: code, status: 409, message: "x") }
                h.api.details["a"] = mailboxDetail(id: "a")
                h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true)])
                await h.store.refresh()
                try await mailboxWait({ h.responder.requests.count == 1 && h.store.runningKeys.isEmpty })
                try await Task.sleep(nanoseconds: 20_000_000)
                try expectEqual(h.store.runNotes, [:])
                try expectEqual(h.store.failedAutoTurns, [:])
                try expectEqual(h.store.badgeCount, 0)
            }
        },
        TestCase("mailbox store: un auto que falla cuenta en el badge y notifica una vez; resume lo limpia y vuelve a correr") { @MainActor in
            let h = try harness()
            h.responder.result = { _, _ in throw MailboxResponderError.invalidDraft("x") }
            h.api.details["a"] = mailboxDetail(id: "a")
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true)])
            await h.store.refresh()
            try await mailboxWait({ h.store.failedAutoTurns["a"] != nil && h.store.runningKeys.isEmpty })
            try expectEqual(h.store.badgeCount, 1)
            try expectEqual(h.notified.value.count, 1)
            try expect(h.notified.value[0].body.contains("no pudo responder"), h.notified.value[0].body)
            await h.store.refresh()
            try expectEqual(h.notified.value.count, 1)
            try expectEqual(h.responder.requests.count, 1)
            h.responder.result = { _, _ in .posted(MailboxPostedTurno(turnoID: 3)) }
            try await h.store.resume("a")
            try expectEqual(h.store.failedAutoTurns, [:])
            try await mailboxWait({ h.responder.requests.count == 2 && h.store.runningKeys.isEmpty })
            try expectEqual(h.store.badgeCount, 0)
            // A failure only lasts while the charla is on that turn.
            h.responder.result = { _, _ in throw MailboxResponderError.invalidDraft("x") }
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true, lastAt: "t5")])
            await h.store.refresh()
            try await mailboxWait({ h.store.failedAutoTurns["a"] != nil && h.store.runningKeys.isEmpty })
            h.api.listFallback = .success([summary("a", status: .waiting, auto: true, lastAuthor: "ale", lastAt: "t6")])
            await h.store.refresh()
            try expectEqual(h.store.failedAutoTurns, [:])
            try expectEqual(h.store.badgeCount, 0)
        },
        TestCase("mailbox store: una corrida cancelada que termina tarde no libera la nueva") { @MainActor in
            let h = try harness()
            h.responder.gated = true
            h.api.details["a"] = mailboxDetail(id: "a")
            h.api.listFallback = .success([summary("a", status: .yourTurn)])
            await h.store.refresh()
            try expect(h.store.draft(for: "a", instruction: nil))
            try await mailboxWait({ h.responder.requests.count == 1 })
            h.store.cancelRuns()
            try expect(h.store.draft(for: "a", instruction: nil))
            try await mailboxWait({ h.responder.requests.count == 2 })
            try await Task.sleep(nanoseconds: 30_000_000)
            try expect(h.store.isRunning("a"), "the cancelled run's end must not free the new one")
            h.responder.open()
            try await mailboxWait({ !h.store.isRunning("a") && h.store.drafts["a"] != nil })
        },
        TestCase("mailbox store: el token guardado queda en los secretos de Redactor") { @MainActor in
            let h = try harness()
            let token = "mailbox-token-0123456789"
            try h.store.saveSettings(serverURL: "https://buzon.example.com", token: token)
            h.store.stop()
            try expect(Redactor.registeredSecrets.contains(token))
            try expectEqual(Redactor.redact("Bearer \(token)", secrets: []), "Bearer ***")
            Redactor.unregister(token)
            try expect(!Redactor.registeredSecrets.contains(token))
            Redactor.register("short")
            try expect(!Redactor.registeredSecrets.contains("short"), "short values aren't registered")
        },
        TestCase("mailbox store: auto que falla deja 'no pude responder' y no publica; sin claude no corre") { @MainActor in
            let h = try harness()
            h.responder.result = { _, _ in throw MailboxResponderError.invalidDraft("x") }
            h.api.details["a"] = mailboxDetail(id: "a")
            h.api.listFallback = .success([summary("a", status: .yourTurn, auto: true)])
            await h.store.refresh()
            try await mailboxWait({ h.store.runNotes["a"] != nil })
            try expect(h.store.runNotes["a"]?.hasPrefix(MailboxStore.autoFailedText) == true)
            try expectEqual(h.api.posted.count, 0)

            let none = try harness(claude: false)
            none.api.listFallback = .success([summary("a", status: .yourTurn, auto: true)])
            await none.store.refresh()
            try expectEqual(none.responder.requests.count, 0)
            try expect(none.store.responderUnavailableReason?.contains("claude") == true)
            try expect(!none.store.draft(for: "a", instruction: nil))
        },
        TestCase("mailbox store: borrador con la instrucción, la carpeta y el envío manual con auto false") { @MainActor in
            let h = try harness()
            let folder = try temporaryDirectory()
            h.api.details["a"] = mailboxDetail(id: "a")
            h.api.listFallback = .success([summary("a", status: .yourTurn)])
            await h.store.refresh()
            try h.store.setContextFolder(folder.path, for: "a")
            try expect(h.store.draft(for: "a", instruction: "Corto"))
            try expect(h.store.isRunning("a"))
            try await mailboxWait({ h.store.drafts["a"] != nil })
            try expectEqual(h.responder.requests[0].mode, .draft)
            try expectEqual(h.responder.requests[0].instruction, "Corto")
            try expectEqual(h.responder.requests[0].contextFolder?.path, folder.path)
            try expectEqual(h.responder.requests[0].me, "ale")
            try expect(h.store.details["a"] != nil)
            let draft = try expectSome(h.store.drafts["a"])
            try await h.store.send(draft.turno(auto: true), to: "a")
            try expectEqual(h.api.posted.count, 1)
            try expectEqual(h.api.posted[0].0.auto, false)
            try expectEqual(h.store.drafts["a"], nil)
        },
        TestCase("mailbox store: crear charla, propuesta desde texto, auto, reanudar, cerrar, usuarios") { @MainActor in
            let h = try harness()
            await h.store.refresh()
            let users = try await h.store.users()
            try expectEqual(users, ["fede"])
            try expect(h.store.draftProposal(to: ["fede"], title: "T", request: "Quiero X", contextFolder: nil))
            try await mailboxWait({ h.store.proposalDraft != nil })
            let id = try await h.store.createCharla(to: ["fede"], title: "T", proposal: h.store.proposalDraft!, contextFolder: "/tmp/ctx")
            try expectEqual(id, "c-new001")
            try expectEqual(h.api.created[0].to, ["fede"])
            try expectEqual(h.store.contextFolder(for: "c-new001"), "/tmp/ctx")
            try await h.store.saveAuto(MailboxAutoSettings(enabled: true, maxTurns: 50), for: "a", contextFolder: "/tmp/a")
            try expectEqual(h.api.savedAuto[0].0.maxTurns, 20)
            try expectEqual(h.store.contextFolder(for: "a"), "/tmp/a")
            try await h.store.resume("a")
            try await h.store.close("a", summary: "Listo")
            try expectEqual(h.api.resumed, ["a"])
            try expectEqual(h.api.closed.map(\.1), ["Listo"])
        },
        TestCase("mailbox store: probar conexión y borrar la configuración") { @MainActor in
            let h = try harness()
            let ok = await h.store.testConnection(serverURL: "https://buzon.example.com", token: nil)
            try expectEqual(try ok.get(), "ale")
            let bad = await h.store.testConnection(serverURL: "nope", token: "x")
            guard case .failure(let error) = bad else { throw TestFailure(description: "expected a failure") }
            try expectEqual(error.code, .invalid)
            h.api.meResult = .failure(MailboxError(code: .unauthorized, status: 401))
            let rejected = await h.store.testConnection(serverURL: "https://buzon.example.com", token: "x")
            guard case .failure(let unauthorized) = rejected else { throw TestFailure(description: "expected a failure") }
            try expectEqual(unauthorized.code, .unauthorized)
            try h.store.clearSettings()
            try expect(!h.store.isConfigured)
            try expectEqual(h.store.settings, nil)
            try expectEqual(h.secrets.peek(MailboxStore.tokenKey), nil)
            try expectEqual(h.store.connection, .notConfigured)
        },
    ]
}
