import Foundation
import PRBarCore

private struct FakeGitHubLookup: TicketPRLookup {
    let states: [String: [TicketPRState]]
    func ticketPRStates(key: String, in repo: RepoRef, token: String) async throws -> [TicketPRState] {
        states[key]?.filter { $0.repo == repo } ?? []
    }
}

private struct FakeJira: JiraAPI {
    let statuses: [String: String]
    func issueStatus(key: String, credentials: JiraCredentials) async throws -> String { statuses[key] ?? "To Do" }
    func transitionID(key: String, toStatus: String, credentials: JiraCredentials) async throws -> String { "10" }
    func performTransition(key: String, transitionID: String, credentials: JiraCredentials) async throws {}
}

enum JiraSyncCoordinatorTests {
    static let cases: [TestCase] = [
        TestCase("coordinator: both PRs merged → suggest In Staging") {
            let back = RepoRef(owner: "o", name: "Progress-Monitoring")
            let front = RepoRef(owner: "o", name: "Progress-MonitoringFront")
            var jira = JiraSettings()
            jira.enabled = true; jira.site = "s"; jira.email = "e"
            jira.repos = [
                JiraRepoBinding(repo: back, project: "TIME", role: .back),
                JiraRepoBinding(repo: front, project: "TIME", role: .front),
            ]
            let lookup = FakeGitHubLookup(states: ["TIME-9": [
                TicketPRState(repo: back, isDraft: false, isMerged: true),
                TicketPRState(repo: front, isDraft: false, isMerged: true),
            ]])
            let coord = JiraSyncCoordinator(jira: FakeJira(statuses: ["TIME-9": "Code Review"]),
                                            lookup: lookup, settings: jira, credentials: JiraCredentials(site: "s", email: "e", token: "t"))
            let suggestions = try await coord.suggestions(forKeys: ["TIME-9"])
            try expectEqual(suggestions, [JiraSuggestion(key: "TIME-9", fromStatus: "Code Review", toStage: .inStaging)])
        },
        TestCase("coordinator: front still in review → no In Staging suggestion") {
            let back = RepoRef(owner: "o", name: "Progress-Monitoring")
            let front = RepoRef(owner: "o", name: "Progress-MonitoringFront")
            var jira = JiraSettings()
            jira.enabled = true
            jira.repos = [
                JiraRepoBinding(repo: back, project: "TIME", role: .back),
                JiraRepoBinding(repo: front, project: "TIME", role: .front),
            ]
            let lookup = FakeGitHubLookup(states: ["TIME-9": [
                TicketPRState(repo: back, isDraft: false, isMerged: true),
                TicketPRState(repo: front, isDraft: false, isMerged: false),
            ]])
            let coord = JiraSyncCoordinator(jira: FakeJira(statuses: ["TIME-9": "Code Review"]),
                                            lookup: lookup, settings: jira, credentials: JiraCredentials(site: "s", email: "e", token: "t"))
            let suggestions = try await coord.suggestions(forKeys: ["TIME-9"])
            try expectEqual(suggestions, [])
        },
    ]
}
