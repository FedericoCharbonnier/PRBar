import Foundation

/// The subset of GitHubClient the coordinator needs, so it can be faked in tests.
public protocol TicketPRLookup: Sendable {
    func ticketPRStates(key: String, in repo: RepoRef, token: String) async throws -> [TicketPRState]
}
extension GitHubClient: TicketPRLookup {}

public struct JiraSyncCoordinator: Sendable {
    private let jira: JiraAPI
    private let lookup: TicketPRLookup
    private let settings: JiraSettings
    private let credentials: JiraCredentials
    private let githubToken: String

    public init(jira: JiraAPI, lookup: TicketPRLookup, settings: JiraSettings,
                credentials: JiraCredentials, githubToken: String = "") {
        self.jira = jira
        self.lookup = lookup
        self.settings = settings
        self.credentials = credentials
        self.githubToken = githubToken
    }

    /// For each key: find its project, gather PR states across that project's repos (open + merged),
    /// aggregate to a target stage, read the current Jira status, and plan a forward suggestion.
    public func suggestions(forKeys keys: [String]) async throws -> [JiraSuggestion] {
        guard settings.enabled else { return [] }
        var result: [JiraSuggestion] = []
        for key in keys {
            guard let project = project(forKey: key) else { continue }
            var states: [TicketPRState] = []
            for binding in settings.repos(forProject: project) {
                states += (try? await lookup.ticketPRStates(key: key, in: binding.repo, token: githubToken)) ?? []
            }
            guard let target = JiraTicketModel.targetStage(for: states) else { continue }
            guard let current = try? await jira.issueStatus(key: key, credentials: credentials) else { continue }
            if let suggestion = JiraSuggestionPlanner.plan(key: key, currentStatus: current, target: target) {
                result.append(suggestion)
            }
        }
        return result
    }

    /// Project = the prefix of the key (TIME-9 → TIME), but only if a binding uses it.
    private func project(forKey key: String) -> String? {
        let prefix = String(key.prefix { $0 != "-" })
        return settings.repos.contains { $0.project == prefix } ? prefix : nil
    }

    public func confirm(_ suggestion: JiraSuggestion) async throws {
        let id = try await jira.transitionID(key: suggestion.key, toStatus: suggestion.toStatus, credentials: credentials)
        try await jira.performTransition(key: suggestion.key, transitionID: id, credentials: credentials)
    }
}
