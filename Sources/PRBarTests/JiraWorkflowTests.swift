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
