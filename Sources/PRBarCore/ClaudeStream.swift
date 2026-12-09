import Foundation

public enum ClaudeError: Error, Equatable, LocalizedError {
    case noResult
    case failed(String)
    case invalidOutput(String)

    public var errorDescription: String? {
        switch self {
        case .noResult: "Claude finished without returning a result."
        case .failed(let message): "Claude failed: \(message)"
        case .invalidOutput(let detail): "Claude returned a result in an invalid format: \(detail)"
        }
    }
}

public enum ClaudeStreamEvent: Equatable, Sendable {
    case agentStarted(total: Int)
    /// Text Claude wrote in an assistant message (not the structured output), trimmed and not empty.
    case text(String)
    /// A tool call: its name and its most telling input (`file_path`, `path`, `pattern`, `skill`, `description`).
    case toolUse(name: String, detail: String?)
    /// The user's Claude Code permission settings denied a tool call (spec HR.3): the tool and its most telling input
    /// (the file), if known. Once per tool and target.
    case permissionDenied(tool: String, target: String?)
}

public struct ClaudeResult: Equatable, Sendable {
    public let isError: Bool
    public let text: String
    /// JSON crudo de `structured_output`, si vino.
    public let structuredJSON: Data?
    public let costUSD: Double?
    /// Los tokens de la corrida (`usage`), si vinieron (spec O).
    public var usage: ClaudeTokenUsage? = nil
}

/// Lee el `--output-format stream-json` de `claude -p`, línea por línea.
public struct ClaudeStreamParser: Sendable {
    public private(set) var agentCount = 0
    public private(set) var result: ClaudeResult?
    /// The Claude Code session of this run (`session_id` of the `system/init` event, spec T.2); nil until it arrives.
    public private(set) var sessionID: String?

    public init() {}

    /// The tool the CLI uses to return the structured output (`--json-schema`): it isn't an activity to show.
    static let hiddenTools: Set<String> = ["StructuredOutput"]

    private struct ToolCall: Sendable {
        let name: String
        let detail: String?
    }

    /// Each tool call by its id, to name the file of a denied one (spec HR.3).
    private var toolCalls: [String: ToolCall] = [:]
    /// The denials already reported (`tool|target`).
    private var denied: Set<String> = []

    /// Only the subagent count (what the review and the analysis show); see `consumeAll`.
    public mutating func consume(_ line: String) -> ClaudeStreamEvent? {
        consumeAll(line).last { event in
            if case .agentStarted = event { return true }
            return false
        }
    }

    /// Every event of a line, in order: each text block and each tool call of an assistant message, and then,
    /// if it started subagents, `agentStarted` with the running total. A `result` line is stored in `result`.
    public mutating func consumeAll(_ line: String) -> [ClaudeStreamEvent] {
        guard let data = line.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["type"] as? String else { return [] }

        switch type {
        case "assistant":
            let content = ((object["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
            var events: [ClaudeStreamEvent] = []
            var agents = 0
            for block in content {
                switch block["type"] as? String {
                case "text":
                    let text = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { events.append(.text(text)) }
                case "tool_use":
                    let name = block["name"] as? String ?? ""
                    if ["Agent", "Task"].contains(name) { agents += 1 }
                    guard !name.isEmpty, !Self.hiddenTools.contains(name) else { continue }
                    let detail = Self.detail(of: block["input"] as? [String: Any] ?? [:], tool: name)
                    if let id = block["id"] as? String { toolCalls[id] = ToolCall(name: name, detail: detail) }
                    events.append(.toolUse(name: name, detail: detail))
                default:
                    continue
                }
            }
            if agents > 0 {
                agentCount += agents
                events.append(.agentStarted(total: agentCount))
            }
            return events
        case "user":
            // A tool result the permission settings denied (spec HR.3): "Permission to read … has been denied", "…
            // denied by your permission settings".
            let content = ((object["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
            var events: [ClaudeStreamEvent] = []
            for block in content where block["type"] as? String == "tool_result" && block["is_error"] as? Bool == true {
                let text = Self.text(of: block["content"])
                guard Self.isPermissionDenial(text) else { continue }
                let call = (block["tool_use_id"] as? String).flatMap { toolCalls[$0] }
                // La salida de un comando (tests, etc.) puede contener esas frases: no es una negación.
                if call?.name == "Bash" { continue }
                if let event = denial(tool: call?.name ?? "?", target: call?.detail ?? Self.deniedTarget(in: text)) { events.append(event) }
            }
            return events
        case "result":
            let structured = object["structured_output"].flatMap { value -> Data? in
                guard !(value is NSNull) else { return nil }
                return try? JSONSerialization.data(withJSONObject: value)
            }
            // An error before any turn (e.g. `--resume` of a session that doesn't exist) has no `result`, only
            // `errors` (checked with the real CLI).
            let errors = (object["errors"] as? [Any])?.compactMap { $0 as? String }.joined(separator: "\n") ?? ""
            result = ClaudeResult(
                isError: object["is_error"] as? Bool ?? false,
                text: (object["result"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? errors,
                structuredJSON: structured,
                costUSD: (object["total_cost_usd"] as? NSNumber)?.doubleValue,
                usage: ClaudeTokenUsage.parse(object["usage"])
            )
            // `permission_denials`: every call the settings denied in the run (spec HR.3).
            return ((object["permission_denials"] as? [[String: Any]]) ?? []).compactMap { deniedCall($0) }
        case "system":
            // Solo el `init` dice de qué sesión es la corrida; los otros eventos de sistema no la cambian.
            if object["subtype"] as? String == "init", sessionID == nil,
               let id = object["session_id"] as? String, !id.isEmpty {
                sessionID = id
            }
            if object["subtype"] as? String == "permission_denied" { return deniedCall(object).map { [$0] } ?? [] }
            return []
        default:
            return []
        }
    }

    /// A denied call as `system/permission_denied` and `permission_denials` give it: `tool_name`, and `tool_input` or the
    /// `tool_use_id` of a call seen before.
    private mutating func deniedCall(_ object: [String: Any]) -> ClaudeStreamEvent? {
        let call = (object["tool_use_id"] as? String).flatMap { toolCalls[$0] }
        let tool = object["tool_name"] as? String ?? call?.name ?? "?"
        let target = (object["tool_input"] as? [String: Any]).flatMap { Self.detail(of: $0, tool: tool) } ?? call?.detail
        return denial(tool: tool, target: target)
    }

    /// `.permissionDenied`, or nil if that tool and target were already reported.
    private mutating func denial(tool: String, target: String?) -> ClaudeStreamEvent? {
        guard denied.insert("\(tool)|\(target ?? "")").inserted else { return nil }
        return .permissionDenied(tool: tool, target: target)
    }

    /// A `tool_result`'s text: a string or text blocks.
    static func text(of content: Any?) -> String {
        if let string = content as? String { return string }
        return ((content as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// The messages Claude Code gives a tool its permission settings denied (spec HR.3).
    public static func isPermissionDenial(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("permission settings")
            || (lower.contains("permission to ") && lower.contains("has been denied"))
            || (lower.contains("requested permissions") && lower.contains("denied"))
    }

    /// "Permission to read /a/.env has been denied." → "/a/.env"; nil if the text doesn't say it that way.
    public static func deniedTarget(in text: String) -> String? {
        guard let start = text.range(of: "Permission to "), let end = text.range(of: " has been denied", range: start.upperBound..<text.endIndex)
        else { return nil }
        let middle = text[start.upperBound..<end.lowerBound]   // "read /a/.env"
        guard let space = middle.firstIndex(of: " ") else { return nil }
        let target = middle[middle.index(after: space)...].trimmingCharacters(in: .whitespaces)
        return target.isEmpty ? nil : target
    }

    /// The call's most telling input: for `Grep` and `Glob` the pattern (their `path` is only where to look); for the
    /// rest the first of `file_path`, `path`, `pattern`, `skill`, `description`.
    static func detail(of input: [String: Any], tool: String = "") -> String? {
        let keys = ["Grep", "Glob"].contains(tool)
            ? ["pattern", "file_path", "path", "skill", "description"]
            : ["file_path", "path", "pattern", "skill", "description"]
        for key in keys {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    public func decodeResult<T: Decodable>(_ type: T.Type) throws -> T {
        guard let result else { throw ClaudeError.noResult }
        if result.isError { throw ClaudeError.failed(result.text.isEmpty ? "error with no details" : result.text) }
        guard let json = result.structuredJSON ?? Self.lastJSONBlock(in: result.text) else {
            throw ClaudeError.invalidOutput("there is no JSON in the response")
        }
        do {
            return try JSONDecoder().decode(T.self, from: json)
        } catch {
            throw ClaudeError.invalidOutput("\(error)")
        }
    }

    static func lastJSONBlock(in text: String) -> Data? {
        let blocks = text.components(separatedBy: "```json").dropFirst()
        guard let last = blocks.last, let end = last.range(of: "```") else { return nil }
        return String(last[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8)
    }
}

/// The "Claude is working…" line of the chat (spec B.2): what the last tool call does, with paths relative to the
/// worktree.
public enum ChatActivity {
    public static func describe(_ event: ClaudeStreamEvent, root: URL?) -> String? {
        guard case .toolUse(let name, let detail) = event else { return nil }
        let target = detail.map { relative($0, to: root) }
        switch name {
        case "Read": return target.map { "Reading \($0)" } ?? "Reading files"
        case "Grep": return target.map { "Searching for “\($0)”" } ?? "Searching the code"
        case "Glob": return target.map { "Looking for \($0)" } ?? "Listing files"
        case "Edit", "Write", "MultiEdit": return target.map { "Editing \($0)" } ?? "Editing files"
        case "Skill": return target.map { "Using the \($0) skill" } ?? "Using a skill"
        case "Agent", "Task": return "Running a subagent"
        default: return "Using \(name)"
        }
    }

    static func relative(_ path: String, to root: URL?) -> String {
        guard let root, path.hasPrefix("/") else { return path }
        let bases = [root.standardizedFileURL.path, root.resolvingSymlinksInPath().path, "/private" + root.standardizedFileURL.path]
        for base in bases where path.hasPrefix(base + "/") {
            return String(path.dropFirst(base.count + 1))
        }
        return path
    }
}
