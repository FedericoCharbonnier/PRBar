import Foundation
import PRBarCore

enum JiraConfigTests {
    static let cases: [TestCase] = [
        TestCase("jira config: absent in JSON → disabled with no bindings") {
            let config = try JSONCoding.decoder.decode(AppConfig.self, from: Data(#"{}"#.utf8))
            try expectEqual(config.jira.enabled, false)
            try expectEqual(config.jira.site, "")
            try expectEqual(config.jira.email, "")
            try expectEqual(config.jira.repos, [])
        },
        TestCase("jira config: round-trips repo bindings") {
            var config = AppConfig()
            config.jira.enabled = true
            config.jira.site = "neocoast-team-vkp76o41.atlassian.net"
            config.jira.email = "me@neocoast.com"
            config.jira.repos = [
                JiraRepoBinding(repo: RepoRef(owner: "OnYourMarkProduct", name: "Progress-Monitoring"), project: "TIME", role: .back),
                JiraRepoBinding(repo: RepoRef(owner: "OnYourMarkProduct", name: "Progress-MonitoringFront"), project: "TIME", role: .front),
                JiraRepoBinding(repo: RepoRef(owner: "OnYourMarkProduct", name: "AI-Coach"), project: "COACH", role: .single),
            ]
            let back = try JSONCoding.decoder.decode(AppConfig.self, from: JSONCoding.encoder.encode(config))
            try expectEqual(back.jira, config.jira)
            try expectEqual(back.jira.repos[0].role, .back)
        },
        TestCase("jira config: sibling repos for a TIME repo are back+front") {
            var jira = JiraSettings()
            jira.repos = [
                JiraRepoBinding(repo: RepoRef(owner: "o", name: "Progress-Monitoring"), project: "TIME", role: .back),
                JiraRepoBinding(repo: RepoRef(owner: "o", name: "Progress-MonitoringFront"), project: "TIME", role: .front),
                JiraRepoBinding(repo: RepoRef(owner: "o", name: "AI-Coach"), project: "COACH", role: .single),
            ]
            let timeRepos = jira.repos(forProject: "TIME").map(\.repo.name).sorted()
            try expectEqual(timeRepos, ["Progress-Monitoring", "Progress-MonitoringFront"])
            try expectEqual(jira.project(for: RepoRef(owner: "o", name: "AI-Coach")), "COACH")
            try expectEqual(jira.project(for: RepoRef(owner: "o", name: "Unknown")), nil)
        },
    ]
}
