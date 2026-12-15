# PRBar Jira Status Sync — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When a ticket's PR(s) change state, PRBar suggests the matching Jira transition (In Progress → Code Review → In Staging), advancing a back+front ticket only once both PRs reach the same milestone, and applies it on the user's confirmation.

**Architecture:** Pure value-logic (key extraction, milestone, aggregation, suggestion) in `PRBarCore`, a `JiraClient` mirroring `SlackClient` (HTTPTransport + Basic auth + Keychain), a GitHub lookup that includes merged PRs so pairs can be evaluated, and a coordinator that builds suggestions each refresh and surfaces them in the popover with Confirm/Dismiss. Nothing transitions Jira without a click.

**Tech Stack:** Swift, Swift Concurrency, existing `HTTPTransport`/`KeychainStore`/`ConfigStore`, Jira REST v3, custom `TestCase`/`FakeTransport` test harness (registered in `Sources/PRBarTests/main.swift`).

---

## Reference facts (from the spec, verified in-repo)

- Jira site: `neocoast-team-vkp76o41.atlassian.net`. Projects TIME and COACH share one global workflow.
- PR-driven statuses, ordered: `In Progress` (1) → `Code Review` (2) → `In Staging` (3). Out of scope and later in the order: `In Staging 2`, `Ready for UAT`, `In UAT`, `To Be Released`, `Done`. Before the range: `To Do`, `Blocked`.
- `PullRequest` (`Sources/PRBarCore/Models.swift`) has `repo: RepoRef`, `headRef: String`, `isDraft: Bool`, `reviewDecision: ReviewDecision`. It models **open** PRs only (no merged flag) — merged PRs come from the GitHub lookup in Task 7.
- `ReviewDecision` (`Sources/PRBarWire/WireLeaves.swift:708`): `approved, changesRequested, reviewRequired, none`.
- Client pattern: see `Sources/PRBarCore/SlackClient.swift` (protocol + struct, `HTTPTransport`, `PRBarError`, per-call token). Transport stub in tests: `FakeTransport([(status, headers, body)])`.
- Test style: `enum XxxTests { static let cases: [TestCase] = [ TestCase("name") { try expectEqual(...) } ] }`, registered by adding `+ XxxTests.cases` in `Sources/PRBarTests/main.swift`.
- Config: add fields to `AppConfig` in `Sources/PRBarCore/Config.swift` with a `CodingKeys` entry and a `decodeIfPresent(... ) ?? default` line in `init(from:)`. Round-trip tested in `ConfigTests`.

## File structure

- Create `Sources/PRBarCore/JiraWorkflow.swift` — status order + PR-driven stage enum (pure).
- Create `Sources/PRBarCore/JiraKeyExtractor.swift` — ticket key from branch/title (pure).
- Create `Sources/PRBarCore/JiraTicketModel.swift` — `TicketPRState`, `JiraRepoRole`, milestone + aggregation (pure).
- Create `Sources/PRBarCore/JiraSuggestion.swift` — `JiraSuggestion` + `JiraSuggestionPlanner` (pure).
- Create `Sources/PRBarCore/JiraClient.swift` — `JiraAPI` protocol + `JiraClient` (HTTPTransport, Basic auth).
- Modify `Sources/PRBarCore/Config.swift` — add `JiraSettings` + wire into `AppConfig`.
- Modify `Sources/PRBarCore/GitHubClient.swift` — add `pullRequestsMatching(key:in:token:)` (open + merged via Search API).
- Create `Sources/PRBarCore/JiraSyncCoordinator.swift` — ties lookup + aggregation + planner + client together.
- Modify popover UI + a Jira settings pane (Task 8), following the Slack pane.
- Create tests `Sources/PRBarTests/Jira*Tests.swift` and register them in `main.swift`.

---

### Task 1: Jira workflow model (status order + PR-driven stage)

**Files:**
- Create: `Sources/PRBarCore/JiraWorkflow.swift`
- Test: `Sources/PRBarTests/JiraWorkflowTests.swift`
- Modify: `Sources/PRBarTests/main.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Sources/PRBarTests/JiraWorkflowTests.swift
import Foundation
import PRBarCore

enum JiraWorkflowTests {
    static let cases: [TestCase] = [
        TestCase("jira workflow: PR-driven stages map to status names") {
            try expectEqual(JiraStage.inProgress.statusName, "In Progress")
            try expectEqual(JiraStage.codeReview.statusName, "Code Review")
            try expectEqual(JiraStage.inStaging.statusName, "In Staging")
        },
        TestCase("jira workflow: stages are ordered") {
            try expect(JiraStage.inProgress < JiraStage.codeReview)
            try expect(JiraStage.codeReview < JiraStage.inStaging)
        },
        TestCase("jira workflow: status order places PR range between To Do and UAT") {
            try expect(JiraWorkflow.order(of: "To Do")! < JiraWorkflow.order(of: "In Progress")!)
            try expect(JiraWorkflow.order(of: "In Staging")! < JiraWorkflow.order(of: "Ready for UAT")!)
            try expect(JiraWorkflow.order(of: "In Staging")! < JiraWorkflow.order(of: "Done")!)
        },
        TestCase("jira workflow: unknown status has no order") {
            try expectEqual(JiraWorkflow.order(of: "Nonsense"), nil)
        },
    ]
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test 2>&1 | grep -i jira` (the harness is a test executable; run `swift run PRBarTests` if `swift test` is not wired — check `Package.swift` targets first).
Expected: FAIL — `JiraStage` / `JiraWorkflow` not defined.

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/PRBarCore/JiraWorkflow.swift
import Foundation

/// The PR-driven portion of the Jira workflow. PRBar only ever targets these three statuses.
public enum JiraStage: Int, Comparable, Sendable, CaseIterable {
    case inProgress = 1
    case codeReview = 2
    case inStaging = 3

    public var statusName: String {
        switch self {
        case .inProgress: return "In Progress"
        case .codeReview: return "Code Review"
        case .inStaging: return "In Staging"
        }
    }

    public static func < (lhs: JiraStage, rhs: JiraStage) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The full ordered workflow shared by TIME and COACH. Used to decide whether a ticket's current
/// status is before (advanceable) or after (leave alone) the PR-driven range.
public enum JiraWorkflow {
    /// Status name → position. Matches the neocoast global workflow.
    public static let ordered: [String] = [
        "To Do", "Blocked",          // position 0 group (not started)
        "In Progress",               // 2
        "Code Review",               // 3
        "In Staging",                // 4
        "In Staging 2",              // 5
        "Ready for UAT",             // 6
        "In UAT",                    // 7
        "To Be Released",            // 8
        "Done",                      // 9
    ]
    private static let index: [String: Int] =
        Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset) })

    public static func order(of statusName: String) -> Int? { index[statusName] }
    /// Order of a PR-driven stage within the full workflow.
    public static func order(of stage: JiraStage) -> Int { index[stage.statusName]! }
    /// The status that should block any automatic suggestion.
    public static let blockedStatus = "Blocked"
}
```

- [ ] **Step 4: Run test to verify it passes**

Run the test executable (see Step 2). Expected: the four `jira workflow:` cases PASS.

- [ ] **Step 5: Register the suite + commit**

Add `    + JiraWorkflowTests.cases` to the chain in `Sources/PRBarTests/main.swift`.

```bash
git add Sources/PRBarCore/JiraWorkflow.swift Sources/PRBarTests/JiraWorkflowTests.swift Sources/PRBarTests/main.swift
git commit -m "feat(jira): workflow stages and status order"
```

---

### Task 2: Ticket key extraction

**Files:**
- Create: `Sources/PRBarCore/JiraKeyExtractor.swift`
- Test: `Sources/PRBarTests/JiraKeyExtractorTests.swift`
- Modify: `Sources/PRBarTests/main.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Sources/PRBarTests/JiraKeyExtractorTests.swift
import Foundation
import PRBarCore

enum JiraKeyExtractorTests {
    static let cases: [TestCase] = [
        TestCase("key: from branch, type prefix") {
            try expectEqual(JiraKeyExtractor.key(branch: "feature/TIME-859", title: "whatever"), "TIME-859")
            try expectEqual(JiraKeyExtractor.key(branch: "fix/TIME-852-report", title: "x"), "TIME-852")
        },
        TestCase("key: falls back to title when branch has none") {
            try expectEqual(JiraKeyExtractor.key(branch: "staging", title: "[COACH-371] logo broken"), "COACH-371")
            try expectEqual(JiraKeyExtractor.key(branch: "fix/cors", title: "COACH-374: allow PATCH"), "COACH-374")
        },
        TestCase("key: none anywhere → nil") {
            try expectEqual(JiraKeyExtractor.key(branch: "chore/qa-md", title: "Add QA.md"), nil)
        },
        TestCase("key: ambiguous (two distinct keys in branch) → nil") {
            try expectEqual(JiraKeyExtractor.key(branch: "feature/TIME-1-and-TIME-2", title: "x"), nil)
        },
        TestCase("key: same key twice is not ambiguous") {
            try expectEqual(JiraKeyExtractor.key(branch: "fix/TIME-5-TIME-5", title: "x"), "TIME-5")
        },
        TestCase("key: lowercase project is not a key") {
            try expectEqual(JiraKeyExtractor.key(branch: "feature/time-9", title: "no key"), nil)
        },
    ]
}
```

- [ ] **Step 2: Run test to verify it fails**

Run the test executable. Expected: FAIL — `JiraKeyExtractor` not defined.

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/PRBarCore/JiraKeyExtractor.swift
import Foundation

/// Finds the Jira issue key for a PR. Branch first, then title. Ambiguous (more than one distinct
/// key) yields nil, which the caller treats as "no ticket".
public enum JiraKeyExtractor {
    // Uppercase project (2+), a hyphen, digits. Word-bounded so "RUNTIME-1" doesn't match "TIME-1".
    private static let pattern = try! NSRegularExpression(pattern: "\\b([A-Z]{2,}-[0-9]+)\\b")

    public static func key(branch: String, title: String) -> String? {
        if let fromBranch = singleKey(in: branch) { return fromBranch }
        return singleKey(in: title)
    }

    private static func singleKey(in text: String) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var found: [String] = []
        for match in pattern.matches(in: text, range: range) {
            if let r = Range(match.range(at: 1), in: text) { found.append(String(text[r])) }
        }
        let distinct = Set(found)
        return distinct.count == 1 ? distinct.first : nil
    }
}
```

Note: `\b` before `[A-Z]{2,}` still allows "RUNTIME-1" to match "TIME-1"? No — `\b` is between a non-word and word char; inside "RUNTIME" there is no boundary before "TIME", so `RUNTIME-1` matches only as `RUNTIME-1` (the whole run), which is a valid-looking key. That is acceptable: it is a distinct single key and will simply not resolve in Jira. The lowercase test guards the common false positive.

- [ ] **Step 4: Run test to verify it passes**

Run the test executable. Expected: the six `key:` cases PASS.

- [ ] **Step 5: Register + commit**

Add `    + JiraKeyExtractorTests.cases` to `main.swift`.

```bash
git add Sources/PRBarCore/JiraKeyExtractor.swift Sources/PRBarTests/JiraKeyExtractorTests.swift Sources/PRBarTests/main.swift
git commit -m "feat(jira): ticket key extraction from branch and title"
```

---

### Task 3: Milestone + aggregation (the back+front rule)

**Files:**
- Create: `Sources/PRBarCore/JiraTicketModel.swift`
- Test: `Sources/PRBarTests/JiraTicketModelTests.swift`
- Modify: `Sources/PRBarTests/main.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Sources/PRBarTests/JiraTicketModelTests.swift
import Foundation
import PRBarCore

private func state(_ name: String, draft: Bool = false, merged: Bool = false) -> TicketPRState {
    TicketPRState(repo: RepoRef(owner: "o", name: name), isDraft: draft, isMerged: merged)
}

enum JiraTicketModelTests {
    static let cases: [TestCase] = [
        TestCase("milestone: draft open → In Progress") {
            try expectEqual(state("r", draft: true).stage, .inProgress)
        },
        TestCase("milestone: ready-for-review open → Code Review") {
            try expectEqual(state("r").stage, .codeReview)
        },
        TestCase("milestone: merged → In Staging") {
            try expectEqual(state("r", merged: true).stage, .inStaging)
        },
        TestCase("aggregate: single PR evaluated alone") {
            try expectEqual(JiraTicketModel.targetStage(for: [state("back", merged: true)]), .inStaging)
        },
        TestCase("aggregate: back merged, front in review → min is Code Review") {
            let states = [state("back", merged: true), state("front")]
            try expectEqual(JiraTicketModel.targetStage(for: states), .codeReview)
        },
        TestCase("aggregate: both merged → In Staging") {
            let states = [state("back", merged: true), state("front", merged: true)]
            try expectEqual(JiraTicketModel.targetStage(for: states), .inStaging)
        },
        TestCase("aggregate: no PRs → nil") {
            try expectEqual(JiraTicketModel.targetStage(for: []), nil)
        },
    ]
}
```

- [ ] **Step 2: Run test to verify it fails**

Run the test executable. Expected: FAIL — `TicketPRState` / `JiraTicketModel` not defined.

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/PRBarCore/JiraTicketModel.swift
import Foundation

/// A PR's contribution to a ticket's state, from either an open PullRequest or a merged PR found by
/// the GitHub lookup. Deliberately small so the aggregation rule is pure and fixture-testable.
public struct TicketPRState: Equatable, Sendable {
    public let repo: RepoRef
    public let isDraft: Bool
    public let isMerged: Bool

    public init(repo: RepoRef, isDraft: Bool, isMerged: Bool) {
        self.repo = repo
        self.isDraft = isDraft
        self.isMerged = isMerged
    }

    /// Merged wins over draft/open; an open draft is In Progress; any other open PR is Code Review
    /// (approval does not get its own stage).
    public var stage: JiraStage {
        if isMerged { return .inStaging }
        return isDraft ? .inProgress : .codeReview
    }
}

public enum JiraTicketModel {
    /// The ticket advances only as far as its least-advanced PR: `min` across back + front (or the
    /// single PR). `nil` when there are no PRs for the key.
    public static func targetStage(for states: [TicketPRState]) -> JiraStage? {
        states.map(\.stage).min()
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run the test executable. Expected: the seven cases PASS.

- [ ] **Step 5: Register + commit**

Add `    + JiraTicketModelTests.cases` to `main.swift`.

```bash
git add Sources/PRBarCore/JiraTicketModel.swift Sources/PRBarTests/JiraTicketModelTests.swift Sources/PRBarTests/main.swift
git commit -m "feat(jira): PR milestone and back+front min aggregation"
```

---

### Task 4: Suggestion planner (forward-only, respects Blocked and past-staging)

**Files:**
- Create: `Sources/PRBarCore/JiraSuggestion.swift`
- Test: `Sources/PRBarTests/JiraSuggestionTests.swift`
- Modify: `Sources/PRBarTests/main.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Sources/PRBarTests/JiraSuggestionTests.swift
import Foundation
import PRBarCore

enum JiraSuggestionTests {
    static let cases: [TestCase] = [
        TestCase("suggest: current behind target → suggestion forward") {
            let s = JiraSuggestionPlanner.plan(key: "TIME-1", currentStatus: "In Progress", target: .inStaging)
            try expectEqual(s, JiraSuggestion(key: "TIME-1", fromStatus: "In Progress", toStage: .inStaging))
        },
        TestCase("suggest: current equals target → nil") {
            try expectEqual(JiraSuggestionPlanner.plan(key: "TIME-1", currentStatus: "Code Review", target: .codeReview), nil)
        },
        TestCase("suggest: current ahead of target → nil (never regress)") {
            try expectEqual(JiraSuggestionPlanner.plan(key: "TIME-1", currentStatus: "In Staging", target: .codeReview), nil)
        },
        TestCase("suggest: past the PR range (UAT) → nil") {
            try expectEqual(JiraSuggestionPlanner.plan(key: "TIME-1", currentStatus: "Ready for UAT", target: .inStaging), nil)
        },
        TestCase("suggest: blocked ticket → nil") {
            try expectEqual(JiraSuggestionPlanner.plan(key: "TIME-1", currentStatus: "Blocked", target: .codeReview), nil)
        },
        TestCase("suggest: To Do → Code Review is a forward suggestion") {
            let s = JiraSuggestionPlanner.plan(key: "TIME-1", currentStatus: "To Do", target: .codeReview)
            try expectEqual(s?.toStage, .codeReview)
        },
        TestCase("suggest: unknown current status → nil") {
            try expectEqual(JiraSuggestionPlanner.plan(key: "TIME-1", currentStatus: "Mystery", target: .inStaging), nil)
        },
    ]
}
```

- [ ] **Step 2: Run test to verify it fails**

Run the test executable. Expected: FAIL — `JiraSuggestion` / `JiraSuggestionPlanner` not defined.

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/PRBarCore/JiraSuggestion.swift
import Foundation

public struct JiraSuggestion: Equatable, Sendable, Identifiable {
    public let key: String
    public let fromStatus: String
    public let toStage: JiraStage
    public var id: String { key }

    public init(key: String, fromStatus: String, toStage: JiraStage) {
        self.key = key
        self.fromStatus = fromStatus
        self.toStage = toStage
    }

    public var toStatus: String { toStage.statusName }
}

public enum JiraSuggestionPlanner {
    /// Suggest a transition only when the target stage is strictly ahead of the ticket's current
    /// status within the known workflow. Never regress; never touch a Blocked ticket; never act when
    /// the current status is unknown or already past the PR-driven range.
    public static func plan(key: String, currentStatus: String, target: JiraStage) -> JiraSuggestion? {
        if currentStatus == JiraWorkflow.blockedStatus { return nil }
        guard let currentOrder = JiraWorkflow.order(of: currentStatus) else { return nil }
        let targetOrder = JiraWorkflow.order(of: target)
        guard targetOrder > currentOrder else { return nil }
        return JiraSuggestion(key: key, fromStatus: currentStatus, toStage: target)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run the test executable. Expected: the seven `suggest:` cases PASS.

- [ ] **Step 5: Register + commit**

Add `    + JiraSuggestionTests.cases` to `main.swift`.

```bash
git add Sources/PRBarCore/JiraSuggestion.swift Sources/PRBarTests/JiraSuggestionTests.swift Sources/PRBarTests/main.swift
git commit -m "feat(jira): forward-only suggestion planner"
```

---

### Task 5: Jira config (`JiraSettings` + repo roles)

**Files:**
- Modify: `Sources/PRBarCore/Config.swift` (add `JiraRepoRole`, `JiraRepoBinding`, `JiraSettings`; wire into `AppConfig`)
- Test: `Sources/PRBarTests/JiraConfigTests.swift`
- Modify: `Sources/PRBarTests/main.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Sources/PRBarTests/JiraConfigTests.swift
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
```

- [ ] **Step 2: Run test to verify it fails**

Run the test executable. Expected: FAIL — `AppConfig.jira`, `JiraSettings`, `JiraRepoBinding`, `JiraRepoRole` not defined.

- [ ] **Step 3: Write minimal implementation**

Add near the other settings structs in `Sources/PRBarCore/Config.swift`:

```swift
public enum JiraRepoRole: String, Codable, Sendable, CaseIterable { case back, front, single }

public struct JiraRepoBinding: Hashable, Codable, Sendable, Identifiable {
    public var repo: RepoRef
    public var project: String
    public var role: JiraRepoRole
    public var id: String { repo.fullName }

    public init(repo: RepoRef, project: String, role: JiraRepoRole) {
        self.repo = repo
        self.project = project
        self.role = role
    }
}

public struct JiraSettings: Hashable, Codable, Sendable {
    public var enabled = false
    /// Host only, e.g. `neocoast-team-vkp76o41.atlassian.net`.
    public var site = ""
    /// Atlassian account email used for Basic auth (token lives in the Keychain, not here).
    public var email = ""
    public var repos: [JiraRepoBinding] = []

    public init() {}

    enum CodingKeys: String, CodingKey { case enabled, site, email, repos }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        site = try c.decodeIfPresent(String.self, forKey: .site) ?? ""
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        repos = try c.decodeIfPresent([JiraRepoBinding].self, forKey: .repos) ?? []
    }

    public func project(for repo: RepoRef) -> String? {
        repos.first { $0.repo == repo }?.project
    }

    public func repos(forProject project: String) -> [JiraRepoBinding] {
        repos.filter { $0.project == project }
    }
}
```

Then wire into `AppConfig` (struct around `Sources/PRBarCore/Config.swift:477`):
- Add stored property: `public var jira = JiraSettings()` next to `public var slack = SlackSettings()`.
- Add `jira` to the `CodingKeys` enum.
- Add to `init(from:)`: `jira = (try? c.decodeIfPresent(JiraSettings.self, forKey: .jira)) ?? JiraSettings()`.

- [ ] **Step 4: Run test to verify it passes**

Run the test executable. Expected: the three `jira config:` cases PASS. Also run the existing `ConfigTests` to confirm no regression in round-trip.

- [ ] **Step 5: Register + commit**

Add `    + JiraConfigTests.cases` to `main.swift`.

```bash
git add Sources/PRBarCore/Config.swift Sources/PRBarTests/JiraConfigTests.swift Sources/PRBarTests/main.swift
git commit -m "feat(jira): config settings and repo-role bindings"
```

---

### Task 6: JiraClient (status, transitions, transition)

**Files:**
- Create: `Sources/PRBarCore/JiraClient.swift`
- Test: `Sources/PRBarTests/JiraClientTests.swift`
- Modify: `Sources/PRBarTests/main.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Sources/PRBarTests/JiraClientTests.swift
import Foundation
import PRBarCore

private func creds() -> JiraCredentials {
    JiraCredentials(site: "acme.atlassian.net", email: "me@acme.com", token: "tok")
}

enum JiraClientTests {
    static let cases: [TestCase] = [
        TestCase("jira client: issue status uses Basic auth and parses name") {
            let transport = FakeTransport([(200, [:], #"{"fields":{"status":{"name":"Code Review"}}}"#)])
            let status = try await JiraClient(transport: transport).issueStatus(key: "TIME-1", credentials: creds())
            try expectEqual(status, "Code Review")
            let request = transport.requests[0]
            try expectEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/issue/TIME-1?fields=status")
            // Basic base64("me@acme.com:tok")
            let expected = "Basic " + Data("me@acme.com:tok".utf8).base64EncodedString()
            try expectEqual(request.value(forHTTPHeaderField: "Authorization"), expected)
        },
        TestCase("jira client: transitions parse id by target status name") {
            let body = #"{"transitions":[{"id":"31","to":{"name":"In Staging"}},{"id":"21","to":{"name":"Code Review"}}]}"#
            let transport = FakeTransport([(200, [:], body)])
            let id = try await JiraClient(transport: transport).transitionID(key: "TIME-1", toStatus: "In Staging", credentials: creds())
            try expectEqual(id, "31")
        },
        TestCase("jira client: missing transition → PRBarError.jira") {
            let transport = FakeTransport([(200, [:], #"{"transitions":[{"id":"21","to":{"name":"Code Review"}}]}"#)])
            let error = try await expectThrows {
                _ = try await JiraClient(transport: transport).transitionID(key: "TIME-1", toStatus: "In Staging", credentials: creds())
            }
            try expect(error as? PRBarError == .jira("no transition to In Staging"))
        },
        TestCase("jira client: perform transition posts the id") {
            let transport = FakeTransport([(204, [:], "")])
            try await JiraClient(transport: transport).performTransition(key: "TIME-1", transitionID: "31", credentials: creds())
            let request = transport.requests[0]
            try expectEqual(request.httpMethod, "POST")
            try expectEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/issue/TIME-1/transitions")
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            try expectEqual((body?["transition"] as? [String: Any])?["id"] as? String, "31")
        },
        TestCase("jira client: 401 → PRBarError.http") {
            let transport = FakeTransport([(401, [:], "nope")])
            let error = try await expectThrows {
                _ = try await JiraClient(transport: transport).issueStatus(key: "TIME-1", credentials: creds())
            }
            try expect(error as? PRBarError == .http(status: 401, message: "Jira issue/TIME-1"))
        },
    ]
}
```

- [ ] **Step 2: Run test to verify it fails**

Run the test executable. Expected: FAIL — `JiraClient` / `JiraCredentials` not defined. (If `PRBarError.jira` does not exist yet, Step 3 adds it.)

- [ ] **Step 3: Write minimal implementation**

First add a Jira error case. Find `enum PRBarError` (grep: `grep -rn "enum PRBarError" Sources/PRBarCore`) and add, alongside `case slack(String)`:

```swift
    case jira(String)
```
and give it a message in the same `errorDescription`/`description` switch that `slack` uses (mirror the existing `.slack` arm, e.g. `case .jira(let code): return "Jira: \(code)"`).

Then the client:

```swift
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
        if T.self == Empty_marker.self || data.isEmpty { // 204 No Content on transition POST
            return try JSONDecoder().decode(T.self, from: Data("{}".utf8))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw PRBarError.invalidResponse("Jira \(label): \(error)")
        }
    }
}

/// Marker so a 204 body decodes as an empty struct (the transition POST returns no content).
private struct Empty_marker: Decodable {}
```

Note on the 204 handling: the `performTransition` response type is a local `Empty`. Because generics can't compare `T.self` to a private nested type cleanly, simplify by decoding `{}` whenever `data.isEmpty`:

```swift
        if data.isEmpty {
            return try JSONDecoder().decode(T.self, from: Data("{}".utf8))
        }
```
Use this simpler form and delete the `Empty_marker` type and its `if T.self == ...` line.

- [ ] **Step 4: Run test to verify it passes**

Run the test executable. Expected: the five `jira client:` cases PASS.

- [ ] **Step 5: Register + commit**

Add `    + JiraClientTests.cases` to `main.swift`.

```bash
git add Sources/PRBarCore/JiraClient.swift Sources/PRBarCore/Errors*.swift Sources/PRBarTests/JiraClientTests.swift Sources/PRBarTests/main.swift
git commit -m "feat(jira): REST client for status and transitions"
```
(Replace `Errors*.swift` with the actual file holding `PRBarError`, found via grep in Step 3.)

---

### Task 7: GitHub lookup for a key, including merged PRs

**Files:**
- Modify: `Sources/PRBarCore/GitHubClient.swift` (add method to `GitHubAPI` + `GitHubClient`)
- Test: `Sources/PRBarTests/GitHubClientTests.swift` (append cases)

- [ ] **Step 1: Write the failing test**

Append to `GitHubClientTests.cases`:

```swift
        TestCase("github: PRs matching a key include merged, map to TicketPRState") {
            // GitHub search returns open + merged PRs whose head branch or title holds the key.
            let body = #"""
            {"items":[
              {"number":602,"draft":false,"pull_request":{"merged_at":"2026-12-10T00:00:00Z"}},
              {"number":448,"draft":true,"pull_request":{"merged_at":null}}
            ]}
            """#
            let transport = FakeTransport([(200, [:], body)])
            let repo = RepoRef(owner: "o", name: "Progress-Monitoring")
            let states = try await GitHubClient(transport: transport)
                .ticketPRStates(key: "TIME-859", in: repo, token: "t")
            try expectEqual(states.count, 2)
            try expect(states.contains(TicketPRState(repo: repo, isDraft: false, isMerged: true)))
            try expect(states.contains(TicketPRState(repo: repo, isDraft: true, isMerged: false)))
            // Uses the Search API scoped to the repo and the key.
            try expect(transport.requests[0].url?.absoluteString.contains("search/issues") == true)
            try expect(transport.requests[0].url?.absoluteString.contains("TIME-859") == true)
        }
```

- [ ] **Step 2: Run test to verify it fails**

Run the test executable. Expected: FAIL — `ticketPRStates(key:in:token:)` not defined.

- [ ] **Step 3: Write minimal implementation**

Add to the `GitHubAPI` protocol (around `Sources/PRBarCore/GitHubClient.swift:103`):

```swift
    func ticketPRStates(key: String, in repo: RepoRef, token: String) async throws -> [TicketPRState]
```

Add to `GitHubClient` (REST Search API; mirrors the request building already in the file — reuse its existing REST helper if one exists, otherwise build the request like `actionsJobLog` does):

```swift
    public func ticketPRStates(key: String, in repo: RepoRef, token: String) async throws -> [TicketPRState] {
        struct Response: Decodable {
            struct Item: Decodable {
                let number: Int
                let draft: Bool?
                struct PR: Decodable { let merged_at: String? }
                let pull_request: PR?
            }
            let items: [Item]
        }
        // Only PRs (is:pr) in this repo mentioning the key, any state (open or merged/closed).
        let q = "repo:\(repo.fullName) is:pr \(key)"
        var components = URLComponents(string: "https://api.github.com/search/issues")!
        components.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "per_page", value: "20")]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let response: Response = try await restSend(request, label: "search/issues")
        return response.items.compactMap { item in
            guard let pr = item.pull_request else { return nil } // defensive: is:pr already filters
            return TicketPRState(repo: repo, isDraft: item.draft ?? false, isMerged: pr.merged_at != nil)
        }
    }
```

If the file has no `restSend` helper, find how an existing REST method (e.g. `pullRequestFiles` at line 234) decodes its response and reuse that exact helper name here. Grep: `grep -n "private func .*send\|func rest" Sources/PRBarCore/GitHubClient.swift`.

- [ ] **Step 4: Run test to verify it passes**

Run the test executable. Expected: the new `github:` case PASSES.

- [ ] **Step 5: Commit**

```bash
git add Sources/PRBarCore/GitHubClient.swift Sources/PRBarTests/GitHubClientTests.swift
git commit -m "feat(jira): GitHub lookup of a ticket's PRs including merged"
```

---

### Task 8: Coordinator — build suggestions each refresh

**Files:**
- Create: `Sources/PRBarCore/JiraSyncCoordinator.swift`
- Test: `Sources/PRBarTests/JiraSyncCoordinatorTests.swift`
- Modify: `Sources/PRBarTests/main.swift`

This task ties the pieces together with fakes so the whole flow is tested without network.

- [ ] **Step 1: Write the failing test**

```swift
// Sources/PRBarTests/JiraSyncCoordinatorTests.swift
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
            try expectEqual(try await coord.suggestions(forKeys: ["TIME-9"]), [])
        },
    ]
}
```

- [ ] **Step 2: Run test to verify it fails**

Run the test executable. Expected: FAIL — `JiraSyncCoordinator` / `TicketPRLookup` not defined.

- [ ] **Step 3: Write minimal implementation**

```swift
// Sources/PRBarCore/JiraSyncCoordinator.swift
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
```

- [ ] **Step 4: Run test to verify it passes**

Run the test executable. Expected: both `coordinator:` cases PASS.

- [ ] **Step 5: Register + commit**

Add `    + JiraSyncCoordinatorTests.cases` to `main.swift`.

```bash
git add Sources/PRBarCore/JiraSyncCoordinator.swift Sources/PRBarTests/JiraSyncCoordinatorTests.swift Sources/PRBarTests/main.swift
git commit -m "feat(jira): sync coordinator building suggestions per ticket"
```

---

### Task 9: UI + settings wiring (integration)

> This task has no new pure logic to unit-test; it connects Task 8 to the live app, the Keychain, and the popover, following the existing Slack feature end-to-end. Read the referenced files before editing — the view scaffolding is large and must be matched, not reinvented.

**Files (read first, then modify):**
- `Sources/PRBarCore/PRBarCore.swift` / the main coordinator that runs the refresh loop (grep `refreshIntervalMinutes`) — call `JiraSyncCoordinator.suggestions` after PRs refresh, collecting keys via `JiraKeyExtractor.key(branch: pr.headRef, title: pr.title)` over the open PR list, and publish `@Published var jiraSuggestions: [JiraSuggestion]`.
- Keychain: reuse `KeychainStore` with a Jira service, e.g. `KeychainStore(service: "com.federico.prbar.jira")`, key `"token"`. Build `JiraCredentials(site: config.jira.site, email: config.jira.email, token: keychain.read("token") ?? "")`.
- Settings pane: add a Jira pane mirroring the Slack settings view (grep for the Slack settings View and its token field). Fields: enable toggle, site, email, API-token secure field (writes to Keychain, never to `config.json`), and a per-repo table binding repo → project + role. Save via `ConfigStore.update { $0.jira = ... }`.
- Popover: add a "Jira" section listing `jiraSuggestions`, one row per ticket: `"<key> · <fromStatus> → <toStatus>"` with **Confirm** and **Dismiss** buttons. Confirm calls `coordinator.confirm(suggestion)` then refreshes that ticket's badge; on error show the thrown `PRBarError` message. Dismiss removes it from the published list until the next refresh re-derives it. Follow the existing popover section pattern (grep `PopoverSection`).

- [ ] **Step 1: Wire the refresh hook**
Read the main refresh coordinator; after the PR list is refreshed, extract keys and set `jiraSuggestions = (try? await jiraCoordinator.suggestions(forKeys: keys)) ?? []`. Guard on `config.jira.enabled`.

- [ ] **Step 2: Add the Jira settings pane**
Mirror the Slack pane. Token field reads/writes `KeychainStore(service: "com.federico.prbar.jira")`. Everything else goes through `ConfigStore.update`.

- [ ] **Step 3: Add the popover Jira section**
Render `jiraSuggestions` with Confirm/Dismiss. Confirm → `coordinator.confirm`; handle errors with the existing error-banner pattern.

- [ ] **Step 4: Manual smoke test**
Build the app (`swift build` then run the app target, or the project's build script — grep `build/PRBar.app`). With valid Jira credentials and the three repo bindings, open a PR on a TIME ticket, confirm a suggested Code Review transition, and verify the ticket moved in Jira. Merge back only, confirm no In Staging suggestion appears; merge front, confirm the In Staging suggestion appears.

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "feat(jira): settings pane, refresh hook, and popover suggestions"
```

---

## Self-review

- **Spec coverage:** detection (Task 2), repo roles/config (Task 5), PR→status mapping (Tasks 1,3), min aggregation incl. merged (Tasks 3,7), suggest-and-confirm forward-only + Blocked + past-staging (Task 4), JiraClient auth/ops (Task 6), coordinator (Task 8), UX/settings/Keychain (Task 9), tests throughout. All spec sections map to a task.
- **Type consistency:** `JiraStage`, `TicketPRState`, `JiraSuggestion`, `JiraCredentials`, `JiraSettings`, `JiraRepoBinding`, `JiraRepoRole`, `TicketPRLookup`, `JiraAPI`/`JiraClient`, `JiraSyncCoordinator` — names used consistently across tasks. `ticketPRStates(key:in:token:)` identical in Task 7 and Task 8.
- **Placeholders:** none; the one simplification note (204 handling in Task 6) gives the exact final code to use.
- **Open integration detail:** Task 9 intentionally defers exact SwiftUI/view code to the executor because it must match a large existing view layer; signatures, data flow, Keychain service, and section placement are specified.
