import Foundation

/// The `code` of a mailbox error: the server's (`{"error": {"code", "message"}}`), or `network` when the server
/// couldn't be reached. Unknown codes are kept as they come.
public struct MailboxErrorCode: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    // 409: the server's auto-reply rules.
    public static let autoDisabled = MailboxErrorCode(rawValue: "auto_disabled")
    public static let paused = MailboxErrorCode(rawValue: "paused")
    public static let limit = MailboxErrorCode(rawValue: "limit")
    public static let tooSoon = MailboxErrorCode(rawValue: "too_soon")
    public static let closed = MailboxErrorCode(rawValue: "closed")
    /// 409 to an automatic turn sent with `after_turno_id`: it's no longer my turn, or the charla moved past that turn.
    /// Dropped quietly (logged only).
    public static let notYourTurn = MailboxErrorCode(rawValue: "not_your_turn")
    public static let stale = MailboxErrorCode(rawValue: "stale")
    // 403, 404, 400, 401.
    public static let forbidden = MailboxErrorCode(rawValue: "forbidden")
    public static let notFound = MailboxErrorCode(rawValue: "not_found")
    /// 400. The server sends `validation`; it's read as this code.
    public static let invalid = MailboxErrorCode(rawValue: "invalid")
    public static let unauthorized = MailboxErrorCode(rawValue: "unauthorized")
    /// Client side: no connection, a timeout, a 5xx (the proxy with the server down) or a response that isn't the API's.
    public static let network = MailboxErrorCode(rawValue: "network")

    public var description: String { rawValue }
}

/// An error of the mailbox API, with the server's `code` and (for HTTP errors) its status and message.
public struct MailboxError: Error, Hashable, Sendable, LocalizedError {
    public let code: MailboxErrorCode
    /// The HTTP status; `nil` for `network` errors without a response.
    public let status: Int?
    /// The server's message (in Spanish), or the transport's.
    public let message: String

    public init(code: MailboxErrorCode, status: Int? = nil, message: String = "") {
        self.code = code
        self.status = status
        self.message = message
    }

    /// Rejected by the server's auto rules (a 409 to `auto: true`): never retried.
    /// The automatic turn answered something that's no longer current (`not_your_turn`, `stale`): dropped quietly.
    public var isStaleTurn: Bool { code == .notYourTurn || code == .stale }

    public var isAutoRejection: Bool {
        status == 409 || [.autoDisabled, .paused, .limit, .tooSoon, .closed].contains(code)
    }

    /// The server's message (already in Spanish) when there is one; otherwise a Spanish text per code.
    public var errorDescription: String? {
        if status != nil, !message.isEmpty, code != .network { return message }
        if code == .notYourTurn || code == .stale { return "La charla avanzó: el turno automático ya no corresponde." }
        switch code {
        case .unauthorized: return "El buzón rechazó el token. Revisalo en Settings › Buzón."
        case .network: return message.isEmpty ? "Sin conexión con el buzón." : "Sin conexión con el buzón (\(message))."
        case .autoDisabled: return "Tu auto-respuesta está apagada en esta charla."
        case .paused: return "La charla está pausada."
        case .limit: return "Se alcanzó el límite de turnos automáticos."
        case .tooSoon: return "Muy pronto después del último turno automático."
        case .closed: return "La charla está cerrada."
        case .forbidden: return "No podés hacer eso en esta charla."
        case .notFound: return "La charla no existe."
        case .invalid: return "El buzón rechazó los datos."
        default: return "Error del buzón: \(code.rawValue)."
        }
    }
}

/// The mailbox's REST API, one method per route (buzón v2). Every call carries the user's token.
public protocol MailboxAPI: Sendable {
    /// `GET /api/me`.
    func me() async throws -> MailboxUser
    /// `GET /api/users`.
    func users() async throws -> [MailboxUser]
    /// `GET /api/charlas`: open ones plus the last 20 closed, newest first.
    func charlas() async throws -> [CharlaSummary]
    /// `GET /api/charlas/:id`. Marks it as read.
    func charla(id: String) async throws -> CharlaDetail
    /// `POST /api/charlas` → the new id.
    func createCharla(_ charla: MailboxNewCharla) async throws -> String
    /// `POST /api/charlas/:id/turnos`.
    func postTurno(_ turno: MailboxNewTurno, charlaID: String) async throws -> MailboxPostedTurno
    /// `PUT /api/charlas/:id/auto` → the saved settings.
    func saveAuto(_ settings: MailboxAutoSettings, charlaID: String) async throws -> MailboxAutoSettings
    /// `POST /api/charlas/:id/resume`.
    func resume(charlaID: String) async throws
    /// `POST /api/charlas/:id/close`. Only the author.
    func close(charlaID: String, summary: String?) async throws
}

/// The real client, on `HTTPTransport` like `SlackClient`.
public struct MailboxClient: MailboxAPI {
    private let baseURL: URL
    private let token: String
    private let transport: HTTPTransport

    public init(baseURL: URL, token: String, transport: HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.token = token
        self.transport = transport
    }

    public func me() async throws -> MailboxUser {
        try await call("GET", "me")
    }

    public func users() async throws -> [MailboxUser] {
        try await call("GET", "users")
    }

    public func charlas() async throws -> [CharlaSummary] {
        try await call("GET", "charlas")
    }

    public func charla(id: String) async throws -> CharlaDetail {
        try await call("GET", "charlas/\(Self.escaped(id))")
    }

    public func createCharla(_ charla: MailboxNewCharla) async throws -> String {
        struct Response: Decodable { let id: String }
        let response: Response = try await call("POST", "charlas", body: charla)
        return response.id
    }

    public func postTurno(_ turno: MailboxNewTurno, charlaID: String) async throws -> MailboxPostedTurno {
        try await call("POST", "charlas/\(Self.escaped(charlaID))/turnos", body: turno)
    }

    public func saveAuto(_ settings: MailboxAutoSettings, charlaID: String) async throws -> MailboxAutoSettings {
        try await call("PUT", "charlas/\(Self.escaped(charlaID))/auto", body: settings)
    }

    public func resume(charlaID: String) async throws {
        _ = try await raw("POST", "charlas/\(Self.escaped(charlaID))/resume", body: Data("{}".utf8))
    }

    public func close(charlaID: String, summary: String?) async throws {
        struct Body: Encodable { let summary: String? }
        let trimmed = summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await raw("POST", "charlas/\(Self.escaped(charlaID))/close",
                          body: try JSONEncoder().encode(Body(summary: trimmed?.isEmpty == false ? trimmed : nil)))
    }

    // MARK: Private

    /// An id as one path segment (ids are `c-…`/`p-…`, but nothing from the server goes into a URL unescaped).
    static func escaped(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? id
    }

    private func call<T: Decodable>(_ method: String, _ path: String) async throws -> T {
        try decode(try await raw(method, path, body: nil), path: path)
    }

    private func call<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B) async throws -> T {
        try decode(try await raw(method, path, body: try JSONEncoder().encode(body)), path: path)
    }

    private func decode<T: Decodable>(_ data: Data, path: String) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MailboxError(code: .network, message: "unexpected response from /api/\(path): \(error)")
        }
    }

    private func raw(_ method: String, _ path: String, body: Data?) async throws -> Data {
        // The path goes in already escaped (`appendingPathComponent` would escape the `%` again).
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw MailboxError(code: .network, message: "invalid server URL")
        }
        var basePath = components.percentEncodedPath
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.percentEncodedPath = basePath + "/api/" + path
        guard let url = components.url else { throw MailboxError(code: .network, message: "invalid server URL") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MailboxError(code: .network, message: Redactor.redact(error.localizedDescription, secrets: [token]))
        }
        guard (200..<300).contains(response.statusCode) else { throw Self.error(status: response.statusCode, body: data) }
        return data
    }

    /// `{"error": {"code", "message"}}`; without it, the code from the status. A 5xx without the API's body (the proxy
    /// with the server down) counts as `network`.
    static func error(status: Int, body: Data) -> MailboxError {
        struct Envelope: Decodable {
            struct Inner: Decodable { let code: String?; let message: String? }
            let error: Inner?
        }
        let inner = (try? JSONDecoder().decode(Envelope.self, from: body))?.error
        let message = inner?.message ?? ""
        // A 5xx is the server failing, whatever its body: it counts towards the backoff.
        if status >= 500 { return MailboxError(code: .network, status: status, message: message.isEmpty ? "HTTP \(status)" : message) }
        if let code = inner?.code, !code.isEmpty {
            return MailboxError(code: code == "validation" ? .invalid : MailboxErrorCode(rawValue: code), status: status,
                                message: message)
        }
        let code: MailboxErrorCode = switch status {
        case 400: .invalid
        case 401: .unauthorized
        case 403: .forbidden
        case 404: .notFound
        case 409: .closed
        default: .network
        }
        return MailboxError(code: code, status: status, message: message.isEmpty ? "HTTP \(status)" : message)
    }
}
