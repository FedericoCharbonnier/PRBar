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
