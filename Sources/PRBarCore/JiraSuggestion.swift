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

    /// The popover row's text: `"TIME-9 · In Progress → Code Review"`.
    public var rowText: String { "\(key) · \(fromStatus) → \(toStatus)" }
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
