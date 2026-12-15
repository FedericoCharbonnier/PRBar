# PRBar — Jira status sync from PR state

**Date:** 2026-12-15
**Status:** Approved design (pending implementation plan)

## Goal

Keep Jira tickets' status in sync with the state of their pull request(s). When a
ticket is split into a back-end and a front-end PR, the ticket only advances once
**both** PRs have reached the same milestone. PRBar never moves a ticket on its own:
it surfaces a suggested transition that the user confirms with one click.

## Context

- PRBar is a macOS menu-bar app (Swift). It already fetches open PRs per repo via
  `GitHubClient` (GraphQL) and models each PR with `headRefName`, `isDraft`,
  `reviewDecision`, CI state, reviews, `mergeable`, and `mergedAt`
  (`Sources/PRBarCore/GraphQLModels.swift`, `Models.swift`).
- There is **no** Jira integration today.
- Jira site: `neocoast-team-vkp76o41.atlassian.net` (cloudId
  `c6122592-9935-4096-9615-c8e030ab3513`). Projects TIME and COACH share one global
  workflow. PR-driven portion of the pipeline: **In Progress → Code Review → In Staging**.
  Later stages (Ready for UAT, In UAT, To Be Released, Done) are QA/release-driven and
  out of scope for this feature.
- Branch convention observed: the ticket key lives in the branch
  (`feature/TIME-859`, `fix/TIME-852`) and usually also in the PR title
  (`[TIME-861] ...`, `COACH-374: ...`). Release branches (`staging`, `uat`,
  `chore/...`) carry no single key.

## Decisions (confirmed with user)

- **Behavior:** suggest-and-confirm. Nothing is transitioned in Jira without an
  explicit click.
- **Mapping shape:** full cycle (draft / ready-for-review / merged → three statuses).
- **Ticket detection:** by branch name, title as fallback.
- **Post-merge target status:** `In Staging`.
- **Repo roles** confirmed as the table below.

## Components

### 1. Ticket detection (per PR)

- Extract the key with regex `[A-Z]{2,}-\d+`, trying `headRefName` first, then the PR
  title.
- No key in either → the PR has no ticket; ignore it.
- **More than one distinct key** found → ignore (ambiguous; safer than guessing).
- Release/chore branches (`staging`, `uat`, and anything with no key) naturally fall
  out via the "no key" rule.

Unit: `JiraKeyExtractor` — pure function `(branch, title) -> TicketKey?`.

### 2. Repo roles (new config `jira.repos`)

| Repo | Project | Role |
|---|---|---|
| Progress-Monitoring | TIME | back |
| Progress-MonitoringFront | TIME | front |
| AI-Coach | COACH | single (monorepo) |

Config is extensible: a repo entry is `{ repo, project, role }` where role ∈
`{back, front, single}`. Repos not listed are not synced.

### 3. PR milestone → Jira status

| PR state | Milestone (rank) | Jira status |
|---|---|---|
| Open & draft | 1 — In Progress | In Progress |
| Open & ready for review (incl. approved) | 2 — Code Review | Code Review |
| Merged | 3 — In Staging | In Staging |

- Approval does **not** get its own status; an approved-but-unmerged PR stays at
  Code Review (rank 2).
- PRBar only ever targets these three statuses. It never targets or overwrites UAT,
  To Be Released, or Done.

Unit: `PRMilestone` — pure function `PR -> Rank` and `Rank -> JiraStatusName`.

### 4. Aggregation per ticket (the back+front rule)

- For a ticket key, gather **all** PRs that share it across the ticket's repos — both
  the back repo and the front repo for TIME; the single repo for COACH.
- Target rank = **minimum** rank across those PRs.
  - Back merged (3) + front in review (2) → min = 2 → ticket target is Code Review.
    The ticket does **not** advance to In Staging until the front is also merged.
  - Only one PR exists for the key → it is evaluated alone.
- **Merged PRs must be included.** A merged PR leaves the GraphQL `OPEN` list, so
  PRBar performs a targeted GitHub lookup per key across the ticket's repos (open +
  recently merged) to compute the aggregate correctly. (e.g. GitHub search
  `head`/`in:title` by key, state=all, across the configured repos.)

Unit: `TicketAggregator` — `(key, [PR across repos]) -> targetRank`. Pure; the GitHub
lookup that feeds it is a separate collaborator so the rule is unit-testable with
fixtures.

### 5. Suggestion engine (forward-only)

- Read the ticket's current Jira status.
- Compare to the target status derived from `targetRank`.
- Emit a suggestion **only when the target is strictly ahead** of the current status
  within the PR-driven range (In Progress < Code Review < In Staging).
- Never emit a backward transition automatically. A detected regression (target behind
  current) is shown as info only, no action button.
- Respect `Blocked`: if the ticket is Blocked, do not suggest moving over it.
- If the ticket is already past In Staging (UAT/Release/Done), emit nothing.

Unit: `JiraSuggestionPlanner` — `(currentStatus, targetStatus) -> Suggestion?`.

### 6. UX

- **Per-PR row:** a small Jira badge showing the ticket key + its current Jira status.
- **Jira section:** pending suggestions, one line per ticket (back+front aggregated),
  each with **Confirm** / **Dismiss**.
  - Confirm → run the Jira transition; on success, update the badge; on failure, show
    the error (e.g. transition not available in this issue's workflow).
  - Dismiss → hide until the underlying PR state changes again.

### 7. JiraClient (new)

Mirrors the existing `GitHubClient` / `SlackClient` pattern.

- Base URL from config (`neocoast-team-vkp76o41.atlassian.net`), REST API v3.
- Auth: Atlassian account email + API token, stored in `KeychainStore`; a new Jira
  settings pane to enter them.
- Operations:
  - `getIssueStatus(key) -> JiraStatus`
  - `listTransitions(key) -> [Transition]` (map target status name → transition id)
  - `transition(key, transitionId)`
- All calls go through the existing `HTTPTransport`.

### 8. Error handling

- Missing/invalid Jira credentials → feature inert, one clear banner in the Jira
  settings pane; PR tracking itself is unaffected.
- Key not found / ambiguous → no suggestion (silent).
- Target transition not in the issue's current `listTransitions` → Confirm surfaces
  the reason instead of silently failing.
- GitHub lookup failure for a key → skip that ticket's suggestion this cycle; retry
  next refresh.

## Testing

- `JiraKeyExtractor`: branch-first, title fallback, no-key, multi-key ignore.
- `PRMilestone`: draft/ready/approved/merged → correct rank and status.
- `TicketAggregator`: min across back+front including a merged + an open PR; single-PR
  case; all-merged case.
- `JiraSuggestionPlanner`: forward-only, regression suppressed, Blocked respected,
  past-staging suppressed.
- `JiraClient`: against `PRBarRemoteFixtures`-style recorded responses (status,
  transitions, transition POST).

## Out of scope

- Moving tickets to/through UAT, To Be Released, or Done.
- Creating Jira tickets or editing fields other than status.
- Automatic (no-confirm) transitions.
- Repos not listed in `jira.repos`.

## Follow-ups (post-implementation, non-blocking)

Found during Task 9 review; the feature is complete and green without these.

- **Settings fields refetch per keystroke.** Editing the Jira site/email/project fields re-derives suggestions (a Jira `issueStatus` call per ticket key) on every character. Errors are swallowed so it is harmless, just chatty. Fix: debounce, or re-derive only on the enable toggle and on field commit (`onSubmit`), like Slack's purely-local `reprocessSlack`.
- **Single GitHub token across a project's repos.** The coordinator uses the first enabled account's token for every bound repo. If a project's back/front repos ever live under different accounts and the chosen token cannot read one, `ticketPRStates` throws and is swallowed (`try?`), so that repo contributes no PR state — and because the ticket aggregates to the least-advanced PR, a silently-dropped lagging repo could make PRBar suggest advancing a ticket further than it should. Not a concern for the current single-account TIME/COACH setup. Fix if it ever becomes multi-account: pick the token per repo, and treat a lookup failure as "unknown, do not advance" rather than "no PRs".
