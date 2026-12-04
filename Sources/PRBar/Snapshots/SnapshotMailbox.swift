import Foundation
import PRBarCore

/// The Buzón in snapshot mode: a `MailboxStore` on fictional charlas, with an API and a responder that answer from
/// memory (no network, no `claude`) and a token that only lives here.
enum SnapshotMailbox {
    static let me = "sam"
    static let other = "noa"
    static let autoCharla = "ics"
    static let replyCharla = "coach"

    /// A configured store in `directory` (its own `config.json`), already loaded: the list, the details of the auto
    /// charla and the reply charla.
    @MainActor
    static func makeStore(directory: URL, now: Date) async throws -> MailboxStore {
        let configStore = ConfigStore(fileURL: directory.appendingPathComponent("mailbox-config.json"))
        try configStore.update {
            $0.mailbox = MailboxSettings(serverURL: "https://buzon.example.com",
                                         contextFolders: [autoCharla: "/Users/sam/Code/calendar-sync"])
        }
        let data = Sample(now: now)
        let store = MailboxStore(
            configStore: configStore, secrets: TokenStore(key: MailboxStore.tokenKey),
            makeAPI: { _, _ in API(data: data) },
            responder: { _ in .success(Responder(data: data)) },
            notify: { _ in }
        )
        await store.refresh()
        await store.loadDetail(autoCharla)
        await store.loadDetail(replyCharla)
        return store
    }

    // MARK: Fakes

    private struct TokenStore: SecretStore {
        let key: String

        func read(_ key: String) throws -> String? { key == self.key ? "snapshot-token" : nil }
        func exists(_ key: String) throws -> Bool { key == self.key }
        func write(_ value: String?, for key: String) throws {}
    }

    private struct API: MailboxAPI {
        let data: Sample

        func me() async throws -> MailboxUser { MailboxUser(name: SnapshotMailbox.me) }
        func users() async throws -> [MailboxUser] { [SnapshotMailbox.me, SnapshotMailbox.other, "lee", "kai"].map { MailboxUser(name: $0) } }
        func charlas() async throws -> [CharlaSummary] { data.charlas }
        func charla(id: String) async throws -> CharlaDetail {
            guard let detail = data.details[id] else { throw MailboxError(code: .notFound, status: 404) }
            return detail
        }
        func createCharla(_ charla: MailboxNewCharla) async throws -> String { throw SnapshotFakes.refused }
        func postTurno(_ turno: MailboxNewTurno, charlaID: String) async throws -> MailboxPostedTurno { throw SnapshotFakes.refused }
        func saveAuto(_ settings: MailboxAutoSettings, charlaID: String) async throws -> MailboxAutoSettings {
            throw SnapshotFakes.refused
        }
        func resume(charlaID: String) async throws { throw SnapshotFakes.refused }
        func close(charlaID: String, summary: String?) async throws { throw SnapshotFakes.refused }
    }

    private struct Responder: MailboxResponding {
        let data: Sample

        func respond(_ request: MailboxResponderRequest, api: any MailboxAPI) async throws -> MailboxResponderOutcome {
            .draft(data.replyDraft)
        }

        func proposal(_ request: MailboxProposalRequest) async throws -> MailboxProposal { data.newProposal }
    }

    // MARK: Data

    struct Sample: Sendable {
        let charlas: [CharlaSummary]
        let details: [String: CharlaDetail]
        let replyDraft: MailboxTurnDraft
        let newProposal: MailboxProposal

        init(now: Date) {
            let formatter = ISO8601DateFormatter()
            func at(_ minutes: Int) -> String { formatter.string(from: now.addingTimeInterval(TimeInterval(minutes * 60))) }
            let me = SnapshotMailbox.me
            let noa = SnapshotMailbox.other

            let icsProposal = MailboxProposal(
                objective: "Que los eventos importados del calendario no se corran una hora en el cambio de horario.",
                context: "Hoy guardamos las fechas en UTC sin la zona del evento; los recurrentes se rompen dos veces por año.",
                decided: ["Usamos Luxon, ya está en el stack."],
                openQuestions: ["¿Guardamos la zona del evento o la del usuario?", "¿Migramos los eventos viejos?",
                                "¿Alcanza con tests de 2 zonas?"],
                content: "Plan: 1) guardar `tzid` por evento; 2) normalizar al leer; 3) tests con Madrid y Nueva York."
            )
            let ics = CharlaSummary(
                id: SnapshotMailbox.autoCharla, title: "Parser de ICS con zonas horarias", author: me, participants: [me, noa],
                status: .waiting, autoStreak: 3,
                lastTurn: MailboxLastTurn(author: me, kind: .message, auto: true,
                                          preview: "Sobre la 2: de acuerdo con el script, lo sumo al plan como paso 4.",
                                          createdAt: at(-1)),
                myAuto: MailboxMyAuto(enabled: true, maxTurns: 10), updatedAt: at(-1), createdAt: at(-90)
            )
            let coachProposal = MailboxProposal(
                objective: "Unificar el naming de los endpoints de Coach antes de publicar la API.",
                decided: ["Recursos en plural, kebab-case."],
                openQuestions: ["¿`/sessions/:id/messages` o `/messages?session=`?", "¿Versionamos con `/v1` en la ruta?"]
            )
            let coach = CharlaSummary(
                id: SnapshotMailbox.replyCharla, title: "Naming de endpoints de Coach", author: noa, participants: [noa, me],
                status: .yourTurn, unread: true,
                lastTurn: MailboxLastTurn(author: noa, kind: .proposal, auto: false,
                                          preview: "Propuesta con 2 preguntas abiertas.", createdAt: at(-62)),
                updatedAt: at(-62), createdAt: at(-62)
            )
            charlas = [
                CharlaSummary(
                    id: "cron", title: "Migrar el cron de reportes a una cola", author: me, participants: [me, noa],
                    status: .yourTurn, unread: true,
                    lastTurn: MailboxLastTurn(author: noa, kind: .reply, auto: false,
                                              preview: "Objeción en «¿Hace falta feature flag?». Sin flag no hay vuelta atrás rápida.",
                                              createdAt: at(-2)),
                    updatedAt: at(-2), createdAt: at(-200)
                ),
                ics,
                coach,
                CharlaSummary(
                    id: "limits", title: "Límite de mensajes por sesión", author: noa, participants: [noa, me, "lee"],
                    status: .paused, pausedReason: .objection, autoStreak: 4,
                    lastTurn: MailboxLastTurn(author: "lee", kind: .reply, auto: true,
                                              preview: "No estoy de acuerdo con cortar a los 50 mensajes.", createdAt: at(-180)),
                    myAuto: MailboxMyAuto(enabled: true, maxTurns: 6), updatedAt: at(-180), createdAt: at(-600)
                ),
                CharlaSummary(
                    id: "hola", title: "Hola", author: noa, participants: [noa, me], status: .closed,
                    lastTurn: MailboxLastTurn(author: noa, kind: .message, auto: false, preview: "Perfecto, cerramos.",
                                              createdAt: at(-1500)),
                    updatedAt: at(-1500), createdAt: at(-1600)
                ),
            ]
            details = [
                ics.id: CharlaDetail(
                    summary: ics,
                    turnos: [
                        MailboxTurno(id: 1, author: me, kind: .proposal, payload: .proposal(icsProposal), createdAt: at(-90)),
                        MailboxTurno(id: 2, author: noa, kind: .reply, payload: .reply(answers: [
                            MailboxAnswer(questionIndex: 1, stance: .agree, comment: "La del evento; la del usuario solo para mostrar."),
                            MailboxAnswer(questionIndex: 2, stance: .object,
                                          comment: "Sin migrar, los reportes de octubre quedan mal. Propongo un script de una vez."),
                            MailboxAnswer(questionIndex: 3, stance: .question,
                                          comment: "¿Incluimos una zona sin horario de verano, tipo Montevideo?"),
                        ], generalNotes: nil), createdAt: at(-30)),
                        MailboxTurno(id: 3, author: me, kind: .message, auto: true, payload: .message(
                            text: "Sobre la 2: de acuerdo con el script, lo sumo al plan como paso 4. Sobre la 3: sí, agrego Montevideo y Nueva York.",
                            proposesClose: false), createdAt: at(-1)),
                    ],
                    autoSettings: [
                        MailboxParticipantAuto(user: me, settings: MailboxAutoSettings(enabled: true, maxTurns: 10)),
                        MailboxParticipantAuto(user: noa, settings: MailboxAutoSettings(enabled: true, maxTurns: 8)),
                    ]
                ),
                coach.id: CharlaDetail(
                    summary: coach,
                    turnos: [MailboxTurno(id: 1, author: noa, kind: .proposal, payload: .proposal(coachProposal), createdAt: at(-62))],
                    autoSettings: [MailboxParticipantAuto(user: noa, settings: MailboxAutoSettings())]
                ),
            ]
            replyDraft = MailboxTurnDraft(kind: .reply, answers: [
                MailboxAnswer(questionIndex: 1, stance: .agree,
                              comment: "`/sessions/:id/messages`: el mensaje no existe fuera de su sesión."),
                MailboxAnswer(questionIndex: 2, stance: .question,
                              comment: "¿Hay clientes externos? Si no, `/v1` lo sumamos cuando haga falta."),
            ], generalNotes: "Lo demás me parece bien.")
            newProposal = MailboxProposal(
                objective: "Pasar el cron de reportes a una cola con reintentos.",
                context: "El cron de las 3 AM se pisa con el backup y falla una vez por semana.",
                decided: ["BullMQ sobre el Redis que ya tenemos."],
                openQuestions: ["¿Hace falta feature flag?", "¿Cuántos reintentos antes de avisar?"],
                content: "Un worker por tipo de reporte; el cron solo encola."
            )
        }
    }
}
