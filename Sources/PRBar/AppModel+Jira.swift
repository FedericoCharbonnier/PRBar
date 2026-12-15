import Foundation
import PRBarCore

extension AppModel {
    /// Builds the coordinator for the current config + Keychain token, or `nil` when Jira is off or
    /// nothing is configured. A fresh `GitHubClient` is the `TicketPRLookup` (stateless, like `api`).
    private func jiraCoordinator(githubToken: String) -> JiraSyncCoordinator? {
        let jira = configStore.config.jira
        guard jira.enabled, !jira.repos.isEmpty else { return nil }
        let token = (try? jiraSecrets.read("token")) ?? ""
        let credentials = JiraCredentials(site: jira.site, email: jira.email, token: token)
        return JiraSyncCoordinator(
            jira: JiraClient(), lookup: GitHubClient(), settings: jira, credentials: credentials,
            githubToken: githubToken
        )
    }

    /// A GitHub token for the Jira lookup: the first enabled account's (any of them can read the
    /// configured repos). Empty when no account is enabled or `gh` can't produce one.
    private func githubTokenForJira() async -> String {
        guard let login = configStore.config.accounts.first(where: \.enabled)?.login else { return "" }
        return (try? await accounts.token(for: login)) ?? ""
    }

    /// After a refresh: collect the open PRs' ticket keys and ask Jira for forward suggestions.
    /// Guarded by `config.jira.enabled`; clears the list when off or when nothing is suggested.
    func refreshJiraSuggestions(for snapshot: Snapshot) {
        jiraError = nil
        let keys = JiraKeyExtractor.keys(in: snapshot.items.map(\.pr))
        guard configStore.config.jira.enabled, !keys.isEmpty else {
            if !jiraSuggestions.isEmpty { jiraSuggestions = [] }
            return
        }
        Task {
            let token = await githubTokenForJira()
            guard let coordinator = jiraCoordinator(githubToken: token) else {
                jiraSuggestions = []
                return
            }
            jiraSuggestions = (try? await coordinator.suggestions(forKeys: keys)) ?? []
        }
    }

    /// Confirms a suggested transition in Jira, then refreshes so the ticket's status (and the list) re-derive.
    /// A thrown `PRBarError` (or any error) is shown in the popover's Jira section.
    func confirmJiraSuggestion(_ suggestion: JiraSuggestion) {
        jiraError = nil
        Task {
            let token = await githubTokenForJira()
            guard let coordinator = jiraCoordinator(githubToken: token) else { return }
            do {
                try await coordinator.confirm(suggestion)
                jiraSuggestions.removeAll { $0.id == suggestion.id }
                await prStore.refresh()
            } catch {
                jiraError = error.localizedDescription
            }
        }
    }

    /// Dismisses a suggestion locally; the next refresh re-derives it if it still applies.
    func dismissJiraSuggestion(_ suggestion: JiraSuggestion) {
        jiraSuggestions.removeAll { $0.id == suggestion.id }
    }

    /// Jira config changes (toggle, site, email, repo bindings): saved, then suggestions re-derived from the
    /// latest snapshot so the popover doesn't stay stale until the next refresh.
    func updateJiraConfig(_ mutate: (inout AppConfig) -> Void) {
        updateConfig(refresh: false, mutate)
        if let snapshot = prStore.snapshot { refreshJiraSuggestions(for: snapshot) }
    }

    /// Saves (or clears, with `nil`/empty) the Jira API token in the Keychain. Never written to `config.json`.
    func saveJiraToken(_ token: String?) throws {
        try jiraSecrets.write(token, for: "token")
        jiraHasToken = (try? jiraSecrets.exists("token")) ?? false
    }
}
