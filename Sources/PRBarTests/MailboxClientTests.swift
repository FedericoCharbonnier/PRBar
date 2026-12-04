import Foundation
import PRBarCore

private let base = URL(string: "https://buzon.example.com")!

private func client(_ transport: FakeTransport) -> MailboxClient {
    MailboxClient(baseURL: base, token: "tok-123", transport: transport)
}

private func json(_ request: URLRequest) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
}

let mailboxSummaryJSON = #"""
{"id":"c-abc123","title":"Caché de sesiones","author":"fede","participants":["fede","ale"],"status":"your_turn",
 "unread":1,"paused_reason":null,"auto_streak":2,
 "last_turn":{"author":"ale","kind":"reply","auto":1,"preview":"De acuerdo con…","created_at":"2026-12-04T10:00:00.000Z"},
 "my_auto":{"enabled":0,"max_turns":10},"updated_at":"2026-12-04T10:00:00.000Z"}
"""#

let mailboxDetailJSON = #"""
{"id":"c-abc123","title":"Caché de sesiones","author":"fede","participants":["fede","ale"],"status":"paused",
 "unread":false,"paused_reason":"objection","auto_streak":0,
 "last_turn":{"author":"ale","kind":"reply","auto":false,"preview":"…","created_at":"2026-12-04T10:00:00Z"},
 "my_auto":{"enabled":true,"max_turns":5},"updated_at":"2026-12-04T10:00:00Z","created_at":"2026-12-04T09:00:00Z",
 "closing_summary":null,"closed_at":null,
 "turnos":[
  {"id":1,"author":"fede","kind":"proposal","auto":0,"unsure":0,"created_at":"2026-12-04T09:00:00Z",
   "payload":{"objective":"Cachear sesiones","context":"Redis","decided":["Usar Redis"],"open_questions":["¿TTL?","¿Clave?"],"content":"…"}},
  {"id":2,"author":"ale","kind":"reply","auto":1,"unsure":0,"created_at":"2026-12-04T10:00:00Z",
   "payload":{"answers":[{"question_index":1,"stance":"object","comment":"Muy largo","question":"¿TTL?"},
                         {"question_index":2,"stance":"agree","comment":"Ok","question":"¿Clave?"}],"general_notes":"Bien"}},
  {"id":4,"author":"ale","kind":"reply","auto":false,"unsure":false,"created_at":"2026-12-04T10:01:00Z",
   "payload":{"answers":[],"general_notes":null}},
  {"id":3,"author":"fede","kind":"message","auto":0,"unsure":1,"created_at":"2026-12-04T10:05:00Z",
   "payload":{"text":"¿Cerramos?","proposes_close":true}}],
 "auto_settings":[{"user":"fede","enabled":1,"max_turns":5,"pause_on_objection":1,"pause_on_close_proposal":0,"pause_on_unsure":1},
                  {"user":"ale","enabled":0,"max_turns":10,"pause_on_objection":1,"pause_on_close_proposal":1,"pause_on_unsure":1}]}
"""#

enum MailboxClientTests {
    static let cases: [TestCase] = [
        TestCase("mailbox config: sin `mailbox` es nil; con datos, ida y vuelta") {
            let old = try JSONCoding.decoder.decode(AppConfig.self, from: Data(#"{"launchAtLogin": true}"#.utf8))
            try expectEqual(old.mailbox, nil)
            let partial = try JSONCoding.decoder.decode(AppConfig.self, from: Data(#"{"mailbox": {}}"#.utf8))
            try expectEqual(partial.mailbox, MailboxSettings())
            try expectEqual(partial.mailbox?.serverURL, "https://buzon.fcharbonnier.duckdns.org")
            var config = AppConfig()
            var settings = MailboxSettings(serverURL: "https://b.example.com/")
            settings.setContextFolder(" /tmp/x ", for: "c-1")
            settings.setContextFolder("  ", for: "c-2")
            config.mailbox = settings
            let back = try JSONCoding.decoder.decode(AppConfig.self, from: JSONCoding.encoder.encode(config))
            try expectEqual(back.mailbox?.contextFolders, ["c-1": "/tmp/x"])
            try expectEqual(back.mailbox?.contextFolder(for: "c-1"), "/tmp/x")
            try expectEqual(back.mailbox?.baseURL?.absoluteString, "https://b.example.com")
            try expectEqual(MailboxSettings.baseURL("ftp://x"), nil)
            try expectEqual(MailboxSettings.baseURL("nope"), nil)
        },
        TestCase("mailbox client: GET /api/me con el token") {
            let transport = FakeTransport([(200, [:], #"{"name":"fede"}"#)])
            let me = try await client(transport).me()
            try expectEqual(me, MailboxUser(name: "fede"))
            let request = transport.requests[0]
            try expectEqual(request.url?.absoluteString, "https://buzon.example.com/api/me")
            try expectEqual(request.httpMethod, "GET")
            try expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
        },
        TestCase("mailbox client: GET /api/users") {
            let transport = FakeTransport([(200, [:], #"[{"name":"fede"},{"name":"ale"}]"#)])
            let users = try await client(transport).users()
            try expectEqual(users.map(\.name), ["fede", "ale"])
            try expectEqual(transport.requests[0].url?.path, "/api/users")
        },
        TestCase("mailbox client: GET /api/charlas decodifica la lista (booleanos 0/1)") {
            let transport = FakeTransport([(200, [:], "[\(mailboxSummaryJSON)]")])
            let list = try await client(transport).charlas()
            try expectEqual(transport.requests[0].url?.path, "/api/charlas")
            let charla = try expectSome(list.first)
            try expectEqual(charla.id, "c-abc123")
            try expectEqual(charla.status, .yourTurn)
            try expectEqual(charla.unread, true)
            try expectEqual(charla.pausedReason, nil)
            try expectEqual(charla.autoStreak, 2)
            try expectEqual(charla.lastTurn?.auto, true)
            try expectEqual(charla.lastTurn?.kind, .reply)
            try expectEqual(charla.myAuto, MailboxMyAuto(enabled: false, maxTurns: 10))
            try expectEqual(charla.participants, ["fede", "ale"])
            try expect(charla.updatedDate != nil)
            try expect(charla.needsMe)
        },
        TestCase("mailbox client: GET /api/charlas/:id decodifica turnos, respuestas y auto de todos") {
            let transport = FakeTransport([(200, [:], mailboxDetailJSON)])
            let detail = try await client(transport).charla(id: "c-abc123")
            try expectEqual(transport.requests[0].url?.path, "/api/charlas/c-abc123")
            try expectEqual(detail.summary.status, .paused)
            try expectEqual(detail.summary.pausedReason, .objection)
            try expectEqual(detail.turnos.map(\.id), [1, 2, 4, 3])
            try expectEqual(detail.turnos[2].payload, .reply(answers: [], generalNotes: nil))
            try expectEqual(detail.summary.createdAt, "2026-12-04T09:00:00Z")
            try expectEqual(detail.closingSummary, nil)
            try expectEqual(detail.proposal?.openQuestions, ["¿TTL?", "¿Clave?"])
            try expectEqual(detail.proposal?.decided, ["Usar Redis"])
            try expectEqual(detail.turnos[1].payload, .reply(answers: [
                MailboxAnswer(questionIndex: 1, stance: .object, comment: "Muy largo", question: "¿TTL?"),
                MailboxAnswer(questionIndex: 2, stance: .agree, comment: "Ok", question: "¿Clave?"),
            ], generalNotes: "Bien"))
            try expectEqual(detail.turnos[1].auto, true)
            try expectEqual(detail.turnos[3].payload, .message(text: "¿Cerramos?", proposesClose: true))
            try expectEqual(detail.turnos[3].unsure, true)
            try expectEqual(detail.autoSettings(of: "fede"), MailboxAutoSettings(enabled: true, maxTurns: 5, pauseOnCloseProposal: false))
            try expectEqual(detail.autoSettings(of: "ale")?.enabled, false)
            try expect(!detail.owesReply("fede"), "the author never owes a reply")
            try expect(!detail.owesReply("ale"), "ale already replied")
            try expect(detail.owesReply("sol"))
        },
        TestCase("mailbox client: auto_settings como objeto por usuario") {
            let body = #"{"id":"c-1","status":"waiting","turnos":[],"auto_settings":{"ale":{"enabled":true,"max_turns":3}}}"#
            let detail = try await client(FakeTransport([(200, [:], body)])).charla(id: "c-1")
            try expectEqual(detail.autoSettings, [MailboxParticipantAuto(user: "ale", settings: MailboxAutoSettings(enabled: true, maxTurns: 3))])
            try expectEqual(detail.summary.status, .waiting)
        },
        TestCase("mailbox client: el id va escapado en la ruta") {
            let transport = FakeTransport([(200, [:], #"{"id":"a/b","status":"closed"}"#)])
            _ = try await client(transport).charla(id: "a/b?x")
            try expectEqual(transport.requests[0].url?.absoluteString, "https://buzon.example.com/api/charlas/a%2Fb%3Fx")
        },
        TestCase("mailbox client: POST /api/charlas manda to, title y la propuesta") {
            let transport = FakeTransport([(201, [:], #"{"id":"c-new001"}"#)])
            let proposal = MailboxProposal(objective: "O", context: "C", decided: ["D"], openQuestions: ["Q1"], content: "X")
            let id = try await client(transport).createCharla(MailboxNewCharla(to: ["ale"], title: "T", proposal: proposal))
            try expectEqual(id, "c-new001")
            let request = transport.requests[0]
            try expectEqual(request.httpMethod, "POST")
            try expectEqual(request.url?.path, "/api/charlas")
            try expectEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
            let body = try json(request)
            try expectEqual(body["to"] as? [String], ["ale"])
            try expectEqual(body["title"] as? String, "T")
            let sent = try expectSome(body["proposal"] as? [String: Any])
            try expectEqual(sent["open_questions"] as? [String], ["Q1"])
            try expectEqual(sent["decided"] as? [String], ["D"])
            try expectEqual(sent["objective"] as? String, "O")
        },
        TestCase("mailbox client: POST turnos (reply) manda answers sin el texto de la pregunta") {
            let transport = FakeTransport([(200, [:], #"{"turno_id":7,"paused_reason":"objection"}"#)])
            let turno = MailboxNewTurno.reply([MailboxAnswer(questionIndex: 1, stance: .object, comment: "No", question: "¿TTL?")],
                                              generalNotes: "Notas", auto: true, unsure: true)
            let posted = try await client(transport).postTurno(turno, charlaID: "c-1")
            try expectEqual(posted, MailboxPostedTurno(turnoID: 7, pausedReason: .objection))
            try expectEqual(transport.requests[0].url?.path, "/api/charlas/c-1/turnos")
            let body = try json(transport.requests[0])
            try expectEqual(body["kind"] as? String, "reply")
            try expectEqual(body["auto"] as? Bool, true)
            try expectEqual(body["unsure"] as? Bool, true)
            try expectEqual(body["general_notes"] as? String, "Notas")
            let answers = try expectSome(body["answers"] as? [[String: Any]])
            try expectEqual(answers[0]["question_index"] as? Int, 1)
            try expectEqual(answers[0]["stance"] as? String, "object")
            try expectEqual(answers[0]["comment"] as? String, "No")
            try expect(answers[0]["question"] == nil)
            try expect(body["text"] == nil)
        },
        TestCase("mailbox client: POST turnos (message) y paused_reason null") {
            let transport = FakeTransport([(200, [:], #"{"turno_id":8,"paused_reason":null}"#)])
            let posted = try await client(transport).postTurno(.message("Hola", proposesClose: true), charlaID: "c-1")
            try expectEqual(posted, MailboxPostedTurno(turnoID: 8, pausedReason: nil))
            let body = try json(transport.requests[0])
            try expectEqual(body["kind"] as? String, "message")
            try expectEqual(body["auto"] as? Bool, false)
            try expectEqual(body["text"] as? String, "Hola")
            try expectEqual(body["proposes_close"] as? Bool, true)
            try expect(body["answers"] == nil)
        },
        TestCase("mailbox client: PUT auto manda la configuración y devuelve la guardada") {
            let transport = FakeTransport([(200, [:], #"{"enabled":true,"max_turns":4,"pause_on_objection":false,"pause_on_close_proposal":true,"pause_on_unsure":true}"#)])
            let settings = MailboxAutoSettings(enabled: true, maxTurns: 4, pauseOnObjection: false)
            let saved = try await client(transport).saveAuto(settings, charlaID: "c-1")
            try expectEqual(saved, settings)
            let request = transport.requests[0]
            try expectEqual(request.httpMethod, "PUT")
            try expectEqual(request.url?.path, "/api/charlas/c-1/auto")
            let body = try json(request)
            try expectEqual(body["max_turns"] as? Int, 4)
            try expectEqual(body["pause_on_objection"] as? Bool, false)
            try expectEqual(body["enabled"] as? Bool, true)
        },
        TestCase("mailbox client: resume y close (con y sin resumen)") {
            let transport = FakeTransport([(200, [:], #"{"ok":true}"#), (200, [:], "{}"), (204, [:], "")])
            try await client(transport).resume(charlaID: "c-1")
            try await client(transport).close(charlaID: "c-1", summary: " Listo ")
            try await client(transport).close(charlaID: "c-1", summary: "  ")
            try expectEqual(transport.requests.map(\.httpMethod), ["POST", "POST", "POST"])
            try expectEqual(transport.requests[0].url?.path, "/api/charlas/c-1/resume")
            try expectEqual(transport.requests[1].url?.path, "/api/charlas/c-1/close")
            try expectEqual(try json(transport.requests[1])["summary"] as? String, "Listo")
            try expect(try json(transport.requests[2])["summary"] == nil)
        },
        TestCase("mailbox client: el code del server llega tipado, con status y mensaje") {
            let cases: [(Int, String, MailboxErrorCode)] = [
                (409, "auto_disabled", .autoDisabled), (409, "paused", .paused), (409, "limit", .limit),
                (409, "too_soon", .tooSoon), (409, "closed", .closed), (403, "forbidden", .forbidden),
                (404, "not_found", .notFound), (400, "validation", .invalid), (401, "unauthorized", .unauthorized),
            ]
            for (status, code, expected) in cases {
                let body = #"{"error":{"code":"\#(code)","message":"No se puede"}}"#
                let error = try await expectThrows { _ = try await client(FakeTransport([(status, [:], body)])).charlas() }
                let mailbox = try expectSome(error as? MailboxError)
                try expectEqual(mailbox, MailboxError(code: expected, status: status, message: "No se puede"))
                try expect(mailbox.errorDescription?.isEmpty == false)
            }
            try expect(MailboxError(code: .tooSoon, status: 409).isAutoRejection)
            try expect(!MailboxError(code: .invalid, status: 400).isAutoRejection)
        },
        TestCase("mailbox client: sin cuerpo de error, el code sale del status; 5xx y transporte son network") {
            let cases: [(Int, MailboxErrorCode)] = [(400, .invalid), (401, .unauthorized), (403, .forbidden), (404, .notFound),
                                                    (409, .closed), (502, .network), (500, .network)]
            for (status, expected) in cases {
                let error = try await expectThrows { _ = try await client(FakeTransport([(status, [:], "<html>")])).me() }
                try expectEqual((error as? MailboxError)?.code, expected)
                try expectEqual((error as? MailboxError)?.status, status)
            }
            let failing = FailingTransport(error: URLError(.notConnectedToInternet))
            let error = try await expectThrows { _ = try await MailboxClient(baseURL: base, token: "t", transport: failing).me() }
            try expectEqual((error as? MailboxError)?.code, .network)
            try expectEqual((error as? MailboxError)?.status, nil)
        },
        TestCase("mailbox client: after_turno_id, not_your_turn, stale y 5xx con cuerpo") {
            let transport = FakeTransport([(200, [:], #"{"turno_id":3,"paused_reason":null}"#)])
            var turno = MailboxNewTurno.message("Hola", auto: true)
            turno.afterTurnoID = 12
            _ = try await client(transport).postTurno(turno, charlaID: "c-1")
            try expectEqual(try json(transport.requests[0])["after_turno_id"] as? Int, 12)
            let manual = FakeTransport([(200, [:], #"{"turno_id":4,"paused_reason":null}"#)])
            _ = try await client(manual).postTurno(.message("x"), charlaID: "c-1")
            try expect(try json(manual.requests[0])["after_turno_id"] == nil)
            for (code, expected) in [("not_your_turn", MailboxErrorCode.notYourTurn), ("stale", .stale)] {
                let body = #"{"error":{"code":"\#(code)","message":"m"}}"#
                let error = try await expectThrows { _ = try await client(FakeTransport([(409, [:], body)])).postTurno(turno, charlaID: "c-1") }
                try expectEqual((error as? MailboxError)?.code, expected)
                try expect((error as? MailboxError)?.isStaleTurn == true)
            }
            let body = #"{"error":{"code":"internal","message":"boom"}}"#
            let error = try await expectThrows { _ = try await client(FakeTransport([(503, [:], body)])).charlas() }
            try expectEqual((error as? MailboxError)?.code, .network)
        },
        TestCase("mailbox client: una respuesta que no es de la API es network") {
            let error = try await expectThrows { _ = try await client(FakeTransport([(200, [:], "<html>")])).charlas() }
            try expectEqual((error as? MailboxError)?.code, .network)
        },
        TestCase("mailbox client: un server con ruta base conserva la ruta") {
            let transport = FakeTransport([(200, [:], #"{"name":"fede"}"#)])
            _ = try await MailboxClient(baseURL: URL(string: "https://x.example.com/buzon/")!, token: "t", transport: transport).me()
            try expectEqual(transport.requests[0].url?.absoluteString, "https://x.example.com/buzon/api/me")
        },
    ]
}

/// A transport whose every request fails (no connection).
final class FailingTransport: HTTPTransport, @unchecked Sendable {
    let error: Error
    private(set) var count = 0
    init(error: Error) { self.error = error }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        count += 1
        throw error
    }
}
