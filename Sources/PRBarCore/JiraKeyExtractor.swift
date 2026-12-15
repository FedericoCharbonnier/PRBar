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
