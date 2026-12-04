import Foundation

// The mailbox server's REST API (buzón v2, `buzon-claude/docs/superpowers/specs/2026-12-04-buzon-charlas-design.md`).
// Field names are the server's (snake_case on the wire). Enums keep unknown values (`.other`) so a newer server
// doesn't break decoding.

/// A charla's status for me (the server computes it per user).
public enum CharlaStatus: Hashable, Codable, Sendable {
    case closed, paused, yourTurn, waiting
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "closed": self = .closed
        case "paused": self = .paused
        case "your_turn": self = .yourTurn
        case "waiting": self = .waiting
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .closed: "closed"
        case .paused: "paused"
        case .yourTurn: "your_turn"
        case .waiting: "waiting"
        case .other(let value): value
        }
    }

    public init(from decoder: Decoder) throws { self.init(rawValue: try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Why the server paused the auto-replies of a charla.
public enum MailboxPauseReason: Hashable, Codable, Sendable {
    case objection, closeProposed, unsure, limit
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "objection": self = .objection
        case "close_proposed": self = .closeProposed
        case "unsure": self = .unsure
        case "limit": self = .limit
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .objection: "objection"
        case .closeProposed: "close_proposed"
        case .unsure: "unsure"
        case .limit: "limit"
        case .other(let value): value
        }
    }

    /// For the UI (the Buzón speaks Spanish, like the mockup): "Pausada: <text>".
    public var text: String {
        switch self {
        case .objection: "objeción"
        case .closeProposed: "propuesta de cierre"
        case .unsure: "un Claude no está seguro"
        case .limit: "límite alcanzado"
        case .other(let value): value
        }
    }

    public init(from decoder: Decoder) throws { self.init(rawValue: try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum MailboxTurnoKind: String, Codable, Sendable {
    case proposal, reply, message
}

/// An answer's stance: agree ("De acuerdo"), object ("Objeción"), question ("Pregunta").
public enum MailboxStance: String, Codable, Sendable, CaseIterable {
    case agree, object, question
}

/// `GET /api/me`, `GET /api/users`.
public struct MailboxUser: Hashable, Codable, Sendable {
    public var name: String

    public init(name: String) {
        self.name = name
    }
}

/// `last_turn` of a charla in the list.
public struct MailboxLastTurn: Hashable, Codable, Sendable {
    public var author: String
    public var kind: MailboxTurnoKind
    public var auto: Bool
    public var preview: String
    public var createdAt: String

    public init(author: String, kind: MailboxTurnoKind, auto: Bool, preview: String, createdAt: String) {
        self.author = author
        self.kind = kind
        self.auto = auto
        self.preview = preview
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case author, kind, auto, preview
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        author = try c.decode(String.self, forKey: .author)
        kind = try c.decode(MailboxTurnoKind.self, forKey: .kind)
        auto = try c.decodeLenientBool(.auto) ?? false
        preview = try c.decodeIfPresent(String.self, forKey: .preview) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
}

/// `my_auto` of a charla in the list.
public struct MailboxMyAuto: Hashable, Codable, Sendable {
    public var enabled: Bool
    public var maxTurns: Int

    public init(enabled: Bool = false, maxTurns: Int = MailboxAutoSettings.defaultMaxTurns) {
        self.enabled = enabled
        self.maxTurns = maxTurns
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case maxTurns = "max_turns"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeLenientBool(.enabled) ?? false
        maxTurns = try c.decodeIfPresent(Int.self, forKey: .maxTurns) ?? MailboxAutoSettings.defaultMaxTurns
    }
}

/// A charla in `GET /api/charlas` (and the head of `GET /api/charlas/:id`).
public struct CharlaSummary: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var author: String
    public var participants: [String]
    public var status: CharlaStatus
    public var unread: Bool
    public var pausedReason: MailboxPauseReason?
    public var autoStreak: Int
    public var lastTurn: MailboxLastTurn?
    public var myAuto: MailboxMyAuto
    public var updatedAt: String
    public var createdAt: String

    public init(id: String, title: String, author: String, participants: [String], status: CharlaStatus, unread: Bool = false,
                pausedReason: MailboxPauseReason? = nil, autoStreak: Int = 0, lastTurn: MailboxLastTurn? = nil,
                myAuto: MailboxMyAuto = MailboxMyAuto(), updatedAt: String = "", createdAt: String = "") {
        self.id = id
        self.title = title
        self.author = author
        self.participants = participants
        self.status = status
        self.unread = unread
        self.pausedReason = pausedReason
        self.autoStreak = autoStreak
        self.lastTurn = lastTurn
        self.myAuto = myAuto
        self.updatedAt = updatedAt
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, title, author, participants, status, unread
        case createdAt = "created_at"
        case pausedReason = "paused_reason"
        case autoStreak = "auto_streak"
        case lastTurn = "last_turn"
        case myAuto = "my_auto"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        participants = try c.decodeIfPresent([String].self, forKey: .participants) ?? []
        status = try c.decode(CharlaStatus.self, forKey: .status)
        unread = try c.decodeLenientBool(.unread) ?? false
        pausedReason = try c.decodeIfPresent(MailboxPauseReason.self, forKey: .pausedReason)
        autoStreak = try c.decodeIfPresent(Int.self, forKey: .autoStreak) ?? 0
        lastTurn = try c.decodeIfPresent(MailboxLastTurn.self, forKey: .lastTurn)
        myAuto = try c.decodeIfPresent(MailboxMyAuto.self, forKey: .myAuto) ?? MailboxMyAuto()
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }

    public var isOpen: Bool { status != .closed }

    /// It needs me (the badge and the notification, spec PRBar "Núcleo"): open and paused, or my turn with my auto off.
    public var needsMe: Bool {
        guard isOpen else { return false }
        return status == .paused || (status == .yourTurn && !myAuto.enabled)
    }

    /// The auto trigger's condition (spec "Disparo automático"): my turn, my auto on, not paused.
    public var wantsAutoReply: Bool { status == .yourTurn && myAuto.enabled && pausedReason == nil }

    /// Identifies the charla's current last turn: the notification and the auto trigger happen once per turn.
    public var turnKey: String {
        guard let lastTurn else { return "\(id)|\(updatedAt)" }
        return "\(id)|\(lastTurn.createdAt)|\(lastTurn.author)|\(lastTurn.kind.rawValue)"
    }

    /// `updated_at` as a date (ISO 8601, with or without fractional seconds).
    public var updatedDate: Date? { MailboxDate.parse(updatedAt) }
}

/// The proposal (the first turn of every charla), and the body of `POST /api/charlas`.
public struct MailboxProposal: Hashable, Codable, Sendable {
    public var objective: String
    public var context: String
    public var decided: [String]
    public var openQuestions: [String]
    public var content: String

    public init(objective: String, context: String = "", decided: [String] = [], openQuestions: [String], content: String = "") {
        self.objective = objective
        self.context = context
        self.decided = decided
        self.openQuestions = openQuestions
        self.content = content
    }

    enum CodingKeys: String, CodingKey {
        case objective, context, decided, content
        case openQuestions = "open_questions"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        objective = try c.decodeIfPresent(String.self, forKey: .objective) ?? ""
        context = try c.decodeIfPresent(String.self, forKey: .context) ?? ""
        decided = try c.decodeIfPresent([String].self, forKey: .decided) ?? []
        openQuestions = try c.decodeIfPresent([String].self, forKey: .openQuestions) ?? []
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
    }
}

/// One answer of a `reply` turn. `question` is the question's text, paired by the server in `GET /api/charlas/:id`.
public struct MailboxAnswer: Hashable, Codable, Sendable {
    /// From 1.
    public var questionIndex: Int
    public var stance: MailboxStance
    public var comment: String
    public var question: String?

    public init(questionIndex: Int, stance: MailboxStance, comment: String, question: String? = nil) {
        self.questionIndex = questionIndex
        self.stance = stance
        self.comment = comment
        self.question = question
    }

    enum CodingKeys: String, CodingKey {
        case stance, comment, question
        case questionIndex = "question_index"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        questionIndex = try c.decode(Int.self, forKey: .questionIndex)
        stance = try c.decode(MailboxStance.self, forKey: .stance)
        comment = try c.decodeIfPresent(String.self, forKey: .comment) ?? ""
        question = try c.decodeIfPresent(String.self, forKey: .question)
    }

    /// What goes in `POST …/turnos` (no `question`).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(questionIndex, forKey: .questionIndex)
        try c.encode(stance, forKey: .stance)
        try c.encode(comment, forKey: .comment)
    }
}

/// A turn's payload, by kind.
public enum MailboxTurnoPayload: Hashable, Sendable {
    case proposal(MailboxProposal)
    case reply(answers: [MailboxAnswer], generalNotes: String?)
    case message(text: String, proposesClose: Bool)
}

/// A turn in `GET /api/charlas/:id`.
public struct MailboxTurno: Hashable, Decodable, Sendable, Identifiable {
    public var id: Int
    public var author: String
    public var kind: MailboxTurnoKind
    public var auto: Bool
    public var unsure: Bool
    public var payload: MailboxTurnoPayload
    public var createdAt: String

    public init(id: Int, author: String, kind: MailboxTurnoKind, auto: Bool = false, unsure: Bool = false,
                payload: MailboxTurnoPayload, createdAt: String = "") {
        self.id = id
        self.author = author
        self.kind = kind
        self.auto = auto
        self.unsure = unsure
        self.payload = payload
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, author, kind, auto, unsure, payload
        case createdAt = "created_at"
    }

    private struct ReplyPayload: Decodable {
        let answers: [MailboxAnswer]?
        let general_notes: String?
    }

    private struct MessagePayload: Decodable {
        let text: String?
        let proposes_close: Bool?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        author = try c.decode(String.self, forKey: .author)
        kind = try c.decode(MailboxTurnoKind.self, forKey: .kind)
        auto = try c.decodeLenientBool(.auto) ?? false
        unsure = try c.decodeLenientBool(.unsure) ?? false
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        switch kind {
        case .proposal:
            payload = .proposal(try c.decode(MailboxProposal.self, forKey: .payload))
        case .reply:
            let reply = try c.decode(ReplyPayload.self, forKey: .payload)
            payload = .reply(answers: reply.answers ?? [], generalNotes: reply.general_notes)
        case .message:
            let message = try c.decode(MessagePayload.self, forKey: .payload)
            payload = .message(text: message.text ?? "", proposesClose: message.proposes_close ?? false)
        }
    }

    public var createdDate: Date? { MailboxDate.parse(createdAt) }
}

/// The auto-reply settings of one participant in one charla (`PUT /api/charlas/:id/auto` sends and returns it).
public struct MailboxAutoSettings: Hashable, Codable, Sendable {
    public static let defaultMaxTurns = 10
    public static let maxTurnsRange = 1...20

    public var enabled: Bool
    public var maxTurns: Int
    public var pauseOnObjection: Bool
    public var pauseOnCloseProposal: Bool
    public var pauseOnUnsure: Bool

    public init(enabled: Bool = false, maxTurns: Int = MailboxAutoSettings.defaultMaxTurns, pauseOnObjection: Bool = true,
                pauseOnCloseProposal: Bool = true, pauseOnUnsure: Bool = true) {
        self.enabled = enabled
        self.maxTurns = maxTurns
        self.pauseOnObjection = pauseOnObjection
        self.pauseOnCloseProposal = pauseOnCloseProposal
        self.pauseOnUnsure = pauseOnUnsure
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case maxTurns = "max_turns"
        case pauseOnObjection = "pause_on_objection"
        case pauseOnCloseProposal = "pause_on_close_proposal"
        case pauseOnUnsure = "pause_on_unsure"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeLenientBool(.enabled) ?? false
        maxTurns = try c.decodeIfPresent(Int.self, forKey: .maxTurns) ?? Self.defaultMaxTurns
        pauseOnObjection = try c.decodeLenientBool(.pauseOnObjection) ?? true
        pauseOnCloseProposal = try c.decodeLenientBool(.pauseOnCloseProposal) ?? true
        pauseOnUnsure = try c.decodeLenientBool(.pauseOnUnsure) ?? true
    }
}

/// A participant's auto settings, in `GET /api/charlas/:id` (others' are read-only).
public struct MailboxParticipantAuto: Hashable, Sendable {
    public var user: String
    public var settings: MailboxAutoSettings

    public init(user: String, settings: MailboxAutoSettings) {
        self.user = user
        self.settings = settings
    }
}

/// `GET /api/charlas/:id`: the list's fields, the turns in order and everyone's auto settings.
public struct CharlaDetail: Hashable, Decodable, Sendable, Identifiable {
    public var summary: CharlaSummary
    public var turnos: [MailboxTurno]
    public var autoSettings: [MailboxParticipantAuto]
    /// The author's summary when closing, if any.
    public var closingSummary: String?
    public var closedAt: String?

    public init(summary: CharlaSummary, turnos: [MailboxTurno], autoSettings: [MailboxParticipantAuto] = [],
                closingSummary: String? = nil, closedAt: String? = nil) {
        self.summary = summary
        self.turnos = turnos
        self.autoSettings = autoSettings
        self.closingSummary = closingSummary
        self.closedAt = closedAt
    }

    public var id: String { summary.id }

    enum CodingKeys: String, CodingKey {
        case turnos
        case autoSettings = "auto_settings"
        case closingSummary = "closing_summary"
        case closedAt = "closed_at"
    }

    private struct NamedAuto: Decodable {
        let user: String
        let settings: MailboxAutoSettings

        enum CodingKeys: String, CodingKey { case user, name }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            user = try c.decodeIfPresent(String.self, forKey: .user) ?? c.decode(String.self, forKey: .name)
            settings = try MailboxAutoSettings(from: decoder)
        }
    }

    /// `auto_settings` may come as a list (`[{user, enabled, …}]`) or keyed by user (`{"ale": {enabled, …}}`): the API
    /// spec doesn't fix the shape, so both are read.
    public init(from decoder: Decoder) throws {
        summary = try CharlaSummary(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        turnos = try c.decodeIfPresent([MailboxTurno].self, forKey: .turnos) ?? []
        closingSummary = try c.decodeIfPresent(String.self, forKey: .closingSummary)
        closedAt = try c.decodeIfPresent(String.self, forKey: .closedAt)
        if let list = try? c.decodeIfPresent([NamedAuto].self, forKey: .autoSettings) {
            autoSettings = list.map { MailboxParticipantAuto(user: $0.user, settings: $0.settings) }
        } else if let map = try? c.decodeIfPresent([String: MailboxAutoSettings].self, forKey: .autoSettings) {
            autoSettings = map.keys.sorted().map { MailboxParticipantAuto(user: $0, settings: map[$0]!) }
        } else {
            autoSettings = []
        }
    }

    /// The proposal (always the first turn).
    public var proposal: MailboxProposal? {
        for turno in turnos { if case .proposal(let proposal) = turno.payload { return proposal } }
        return nil
    }

    public func autoSettings(of user: String) -> MailboxAutoSettings? {
        autoSettings.first { $0.user == user }?.settings
    }

    /// `user` still owes the proposal its answers: not its author, and no `reply` of theirs yet (then the responder must
    /// answer with `kind: reply`).
    public func owesReply(_ user: String) -> Bool {
        guard proposal != nil, summary.author != user else { return false }
        return !turnos.contains { $0.author == user && $0.kind == .reply }
    }
}

// MARK: - Requests

/// `POST /api/charlas`.
public struct MailboxNewCharla: Hashable, Encodable, Sendable {
    public var to: [String]
    public var title: String
    public var proposal: MailboxProposal

    public init(to: [String], title: String, proposal: MailboxProposal) {
        self.to = to
        self.title = title
        self.proposal = proposal
    }
}

/// `POST /api/charlas/:id/turnos`. `answers`/`generalNotes` for `reply`, `text`/`proposesClose` for `message`.
public struct MailboxNewTurno: Hashable, Encodable, Sendable {
    public enum Kind: String, Codable, Sendable { case reply, message }

    public var kind: Kind
    public var auto: Bool
    public var unsure: Bool
    public var answers: [MailboxAnswer]?
    public var generalNotes: String?
    public var text: String?
    public var proposesClose: Bool?
    /// The last turn the writer saw (`after_turno_id`): the server refuses an automatic turn (409 `not_your_turn` /
    /// `stale`) if the charla moved on. Sent on every automatic post.
    public var afterTurnoID: Int?

    public init(kind: Kind, auto: Bool, unsure: Bool = false, answers: [MailboxAnswer]? = nil, generalNotes: String? = nil,
                text: String? = nil, proposesClose: Bool? = nil) {
        self.kind = kind
        self.auto = auto
        self.unsure = unsure
        self.answers = answers
        self.generalNotes = generalNotes
        self.text = text
        self.proposesClose = proposesClose
    }

    /// A manual reply (the draft sheet's Send).
    public static func reply(_ answers: [MailboxAnswer], generalNotes: String? = nil, auto: Bool = false,
                             unsure: Bool = false) -> MailboxNewTurno {
        MailboxNewTurno(kind: .reply, auto: auto, unsure: unsure, answers: answers, generalNotes: generalNotes)
    }

    /// A manual free message.
    public static func message(_ text: String, proposesClose: Bool = false, auto: Bool = false,
                               unsure: Bool = false) -> MailboxNewTurno {
        MailboxNewTurno(kind: .message, auto: auto, unsure: unsure, text: text, proposesClose: proposesClose)
    }

    enum CodingKeys: String, CodingKey {
        case kind, auto, unsure, answers, text
        case generalNotes = "general_notes"
        case proposesClose = "proposes_close"
        case afterTurnoID = "after_turno_id"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(afterTurnoID, forKey: .afterTurnoID)
        try c.encode(kind, forKey: .kind)
        try c.encode(auto, forKey: .auto)
        try c.encode(unsure, forKey: .unsure)
        try c.encodeIfPresent(answers, forKey: .answers)
        if let generalNotes, !generalNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try c.encode(generalNotes, forKey: .generalNotes)
        }
        try c.encodeIfPresent(text, forKey: .text)
        try c.encodeIfPresent(proposesClose, forKey: .proposesClose)
    }
}

/// `POST /api/charlas/:id/turnos` → `{turno_id, paused_reason}`.
public struct MailboxPostedTurno: Hashable, Decodable, Sendable {
    public var turnoID: Int
    public var pausedReason: MailboxPauseReason?

    public init(turnoID: Int, pausedReason: MailboxPauseReason? = nil) {
        self.turnoID = turnoID
        self.pausedReason = pausedReason
    }

    enum CodingKeys: String, CodingKey {
        case turnoID = "turno_id"
        case pausedReason = "paused_reason"
    }
}

// MARK: - Helpers

enum MailboxDate {
    static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        // SQLite's `datetime('now')`: "2026-12-04 10:00:00" (UTC).
        let sqlite = DateFormatter()
        sqlite.locale = Locale(identifier: "en_US_POSIX")
        sqlite.timeZone = TimeZone(identifier: "UTC")
        sqlite.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return sqlite.date(from: text)
    }
}

extension KeyedDecodingContainer {
    /// SQLite booleans can arrive as 0/1: both `true`/`false` and numbers are read.
    func decodeLenientBool(_ key: Key) throws -> Bool? {
        if let bool = try? decodeIfPresent(Bool.self, forKey: key) { return bool }
        if let number = try? decodeIfPresent(Int.self, forKey: key) { return number != 0 }
        return nil
    }
}
