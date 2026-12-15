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
