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
