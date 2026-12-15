// Sources/PRBarCore/JiraClient.swift
import Foundation

public struct JiraCredentials: Equatable, Sendable {
    public let site: String   // host only, e.g. acme.atlassian.net
    public let email: String
    public let token: String
    public init(site: String, email: String, token: String) {
        self.site = site; self.email = email; self.token = token
    }
    var authorizationHeader: String {
        "Basic " + Data("\(email):\(token)".utf8).base64EncodedString()
    }
}

public protocol JiraAPI: Sendable {
    func issueStatus(key: String, credentials: JiraCredentials) async throws -> String
    func transitionID(key: String, toStatus: String, credentials: JiraCredentials) async throws -> String
    func performTransition(key: String, transitionID: String, credentials: JiraCredentials) async throws
}

public struct JiraClient: JiraAPI {
    private let transport: HTTPTransport
    private let now: @Sendable () -> Date

    public init(transport: HTTPTransport = URLSessionTransport(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.now = now
    }

    public func issueStatus(key: String, credentials: JiraCredentials) async throws -> String {
        struct Response: Decodable {
            struct Fields: Decodable { struct Status: Decodable { let name: String }; let status: Status }
            let fields: Fields
        }
        let response: Response = try await call(
            path: "issue/\(key)", query: ["fields": "status"], method: "GET", body: nil,
            credentials: credentials, label: "issue/\(key)"
        )
        return response.fields.status.name
    }

    public func transitionID(key: String, toStatus: String, credentials: JiraCredentials) async throws -> String {
        struct Response: Decodable {
            struct Transition: Decodable { let id: String; struct To: Decodable { let name: String }; let to: To }
            let transitions: [Transition]
        }
        let response: Response = try await call(
            path: "issue/\(key)/transitions", query: nil, method: "GET", body: nil,
            credentials: credentials, label: "issue/\(key)/transitions"
        )
        guard let match = response.transitions.first(where: { $0.to.name == toStatus }) else {
            throw PRBarError.jira("no transition to \(toStatus)")
        }
        return match.id
    }

    public func performTransition(key: String, transitionID: String, credentials: JiraCredentials) async throws {
        struct Empty: Decodable {}
        let _: Empty = try await call(
            path: "issue/\(key)/transitions", query: nil, method: "POST",
            body: ["transition": ["id": transitionID]], credentials: credentials, label: "issue/\(key)/transition"
        )
    }

    private func call<T: Decodable>(path: String, query: [String: String]?, method: String,
                                    body: [String: Any]?, credentials: JiraCredentials, label: String) async throws -> T {
        var components = URLComponents()
        components.scheme = "https"
        components.host = credentials.site
        components.path = "/rest/api/3/\(path)"
        if let query { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(credentials.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as PRBarError {
            throw error
        } catch {
            throw PRBarError.network(error.localizedDescription)
        }

        if response.statusCode == 429 {
            let retry = response.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0) } ?? 60
            throw PRBarError.rateLimited(resetAt: now().addingTimeInterval(retry))
        }
        guard (200..<300).contains(response.statusCode) else {
            throw PRBarError.http(status: response.statusCode, message: "Jira \(label)")
        }
        if data.isEmpty { // 204 No Content on transition POST
            return try JSONDecoder().decode(T.self, from: Data("{}".utf8))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw PRBarError.invalidResponse("Jira \(label): \(error)")
        }
    }
}
