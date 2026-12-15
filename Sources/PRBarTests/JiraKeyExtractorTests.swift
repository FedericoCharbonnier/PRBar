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
