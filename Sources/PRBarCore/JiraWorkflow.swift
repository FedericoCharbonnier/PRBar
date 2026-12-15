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
