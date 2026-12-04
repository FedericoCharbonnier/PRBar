import Foundation

/// Settings › Buzón: the mailbox server and, per charla, the local folder its Claude may read. The token is never
/// here: it lives in the Keychain under `MailboxStore.tokenKey`. `AppConfig.mailbox == nil` = no mailbox configured
/// (the popover shows no icon).
public struct MailboxSettings: Hashable, Codable, Sendable {
    public static let defaultServerURL = "https://buzon.fcharbonnier.duckdns.org"

    public var serverURL: String
    /// Charla id → absolute folder. The responder's read-only tools (Read, Grep, Glob) only work inside it.
    public var contextFolders: [String: String]

    public init(serverURL: String = MailboxSettings.defaultServerURL, contextFolders: [String: String] = [:]) {
        self.serverURL = serverURL
        self.contextFolders = contextFolders
    }

    enum CodingKeys: String, CodingKey {
        case serverURL, contextFolders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverURL = (try? c.decodeIfPresent(String.self, forKey: .serverURL)) ?? Self.defaultServerURL
        contextFolders = (try? c.decodeIfPresent([String: String].self, forKey: .contextFolders)) ?? [:]
    }

    /// The server's base URL: trimmed, without trailing slashes, `http` or `https` with a host. `nil` if it isn't one.
    public var baseURL: URL? { Self.baseURL(serverURL) }

    public static func baseURL(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    /// The charla's context folder, if one is set and isn't blank.
    public func contextFolder(for charlaID: String) -> String? {
        contextFolders[charlaID].flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    /// Empty or blank removes it.
    public mutating func setContextFolder(_ path: String?, for charlaID: String) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        contextFolders[charlaID] = trimmed.isEmpty ? nil : trimmed
    }
}
