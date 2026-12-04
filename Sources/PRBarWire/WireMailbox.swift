import Foundation

// `prbar mailbox` (spec 2026-12-04-prbar-buzon-cli): los argumentos y resultados del Buzón que viajan por el socket.
// Los modelos del server (`CharlaSummary`…) quedan en Core; acá van copias planas con valores estables para `--json`.

/// `prbar mailbox list`: los filtros del popover (Abiertas, Te esperan, Cerradas).
public enum MailboxListFilter: String, Codable, CaseIterable, Sendable {
    case open, waiting, closed
}

/// Una pausa de la auto-respuesta (`--pause objection,close,unsure`).
public enum MailboxPauseName: String, Codable, CaseIterable, Sendable {
    /// Aparece una objeción nueva.
    case objection
    /// Alguien propone cerrar la charla.
    case close
    /// Mi Claude no está seguro de qué responder.
    case unsure
}

/// La conexión con el buzón, como la ve el store.
public enum MailboxConnectionState: String, Codable, Sendable {
    case notConfigured, connecting, connected, offline, invalidToken
}

/// `prbar mailbox show`. Nunca lleva el token.
public struct MailboxInfo: Codable, Equatable, Sendable {
    /// La URL guardada (nil sin configuración).
    public var serverURL: String?
    public var hasToken: Bool
    /// URL y token: el popover muestra el ícono.
    public var configured: Bool
    public var connection: MailboxConnectionState
    /// Por qué está `offline`.
    public var problem: String?
    /// Mi nombre en el buzón (`GET /api/me`), cuando ya se conectó.
    public var user: String?
    /// Las charlas que me esperan (el contador del ícono).
    public var waiting: Int
    public var lastRefresh: Date?

    public init(serverURL: String?, hasToken: Bool, configured: Bool, connection: MailboxConnectionState,
                problem: String? = nil, user: String? = nil, waiting: Int = 0, lastRefresh: Date? = nil) {
        self.serverURL = serverURL
        self.hasToken = hasToken
        self.configured = configured
        self.connection = connection
        self.problem = problem
        self.user = user
        self.waiting = waiting
        self.lastRefresh = lastRefresh
    }
}

/// `prbar mailbox check` y `token`: "Connected as <user>".
public struct MailboxCheckInfo: Codable, Equatable, Sendable {
    public var user: String
    public var serverURL: String

    public init(user: String, serverURL: String) {
        self.user = user
        self.serverURL = serverURL
    }
}

/// El último turno de una charla, para la fila de la lista.
public struct CharlaTurnInfo: Codable, Equatable, Sendable {
    public var author: String
    /// proposal, reply o message.
    public var kind: String
    public var auto: Bool
    public var preview: String
    public var createdAt: Date?

    public init(author: String, kind: String, auto: Bool, preview: String, createdAt: Date?) {
        self.author = author
        self.kind = kind
        self.auto = auto
        self.preview = preview
        self.createdAt = createdAt
    }
}

/// Una fila de `prbar mailbox list`, con su estado como el chip del popover.
public struct CharlaInfo: Codable, Equatable, Sendable {
    public enum Chip: String, Codable, Sendable {
        case reply, confirm, auto, paused, answered, closed, autoFailed
    }

    public var id: String
    public var title: String
    public var author: String
    public var participants: [String]
    /// Los demás (autor y participantes sin mí), para "with Ale and Mati".
    public var others: [String]
    /// El estado del server: `your_turn`, `waiting`, `paused`, `closed`…
    public var status: String
    public var chip: Chip
    /// `objection`, `close_proposed`, `unsure`, `limit`… (del server).
    public var pausedReason: String?
    /// Mi auto: prendido, y en qué turno automático va la charla (`autoStreak`) de cuántos.
    public var myAuto: Bool
    public var autoTurn: Int
    public var autoMaxTurns: Int
    public var unread: Bool
    /// La condición del contador: me toca (auto apagado), está pausada o mi auto falló en este turno.
    public var waitingOnMe: Bool
    /// Mi Claude está respondiendo.
    public var running: Bool
    /// El último problema de mi Claude en esta charla.
    public var note: String?
    public var lastTurn: CharlaTurnInfo?
    public var contextFolder: String?
    public var updatedAt: Date?

    public init(id: String, title: String, author: String, participants: [String], others: [String] = [], status: String, chip: Chip,
                pausedReason: String? = nil, myAuto: Bool = false, autoTurn: Int = 0, autoMaxTurns: Int = 10,
                unread: Bool = false, waitingOnMe: Bool = false, running: Bool = false, note: String? = nil,
                lastTurn: CharlaTurnInfo? = nil, contextFolder: String? = nil, updatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.author = author
        self.participants = participants
        self.others = others
        self.status = status
        self.chip = chip
        self.pausedReason = pausedReason
        self.myAuto = myAuto
        self.autoTurn = autoTurn
        self.autoMaxTurns = autoMaxTurns
        self.unread = unread
        self.waitingOnMe = waitingOnMe
        self.running = running
        self.note = note
        self.lastTurn = lastTurn
        self.contextFolder = contextFolder
        self.updatedAt = updatedAt
    }
}

/// `prbar mailbox open`.
public struct MailboxOpenInfo: Codable, Equatable, Sendable {
    public var charla: CharlaInfo
    /// El popover quedó en pantalla.
    public var shown: Bool

    public init(charla: CharlaInfo, shown: Bool) {
        self.charla = charla
        self.shown = shown
    }
}

/// `prbar mailbox auto`: mis ajustes guardados en esa charla.
public struct CharlaAutoInfo: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var enabled: Bool
    public var maxTurns: Int
    public var pauses: [MailboxPauseName]
    public var contextFolder: String?

    public init(id: String, title: String, enabled: Bool, maxTurns: Int, pauses: [MailboxPauseName], contextFolder: String?) {
        self.id = id
        self.title = title
        self.enabled = enabled
        self.maxTurns = maxTurns
        self.pauses = pauses
        self.contextFolder = contextFolder
    }
}

/// `prbar mailbox folder`.
public struct MailboxFolderInfo: Codable, Equatable, Sendable {
    public var id: String
    public var contextFolder: String?

    public init(id: String, contextFolder: String?) {
        self.id = id
        self.contextFolder = contextFolder
    }
}
