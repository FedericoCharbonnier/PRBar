import Foundation
import PRBarCore

enum JiraSuggestionRowTests {
    private static func pr(number: Int, branch: String, title: String) -> PullRequest {
        PullRequest(
            repo: RepoRef(owner: "o", name: "r"), number: number, title: title,
            url: URL(string: "https://github.com/o/r/pull/\(number)")!,
            isDraft: false, author: "me", authorAvatarURL: nil,
            baseRef: "develop", headRef: branch, headOid: "oid\(number)",
            additions: 1, deletions: 0,
            createdAt: at(-60), updatedAt: at(0), lastCommitAt: at(0),
            ciState: .success, reviewDecision: .none, reviews: [], comments: [], requestedReviewers: []
        )
    }

    static let cases: [TestCase] = [
        TestCase("jira suggestion: rowText formats key, from and to") {
            let suggestion = JiraSuggestion(key: "TIME-9", fromStatus: "In Progress", toStage: .codeReview)
            try expectEqual(suggestion.rowText, "TIME-9 · In Progress → Code Review")
        },
        TestCase("jira keys: branch wins, distinct, first-seen order") {
            let prs = [
                pr(number: 1, branch: "feature/TIME-9-foo", title: "Add foo"),
                pr(number: 2, branch: "no-key-here", title: "COACH-3 the thing"),
                pr(number: 3, branch: "feature/TIME-9-again", title: "dup key"),
            ]
            try expectEqual(JiraKeyExtractor.keys(in: prs), ["TIME-9", "COACH-3"])
        },
        TestCase("jira keys: ambiguous PR is skipped, none yields empty") {
            let ambiguous = pr(number: 1, branch: "TIME-1-and-TIME-2", title: "two keys")
            try expectEqual(JiraKeyExtractor.keys(in: [ambiguous]), [])
            let noKey = pr(number: 2, branch: "just-a-branch", title: "no ticket")
            try expectEqual(JiraKeyExtractor.keys(in: [noKey]), [])
        },
    ]
}
