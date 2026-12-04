import ArgumentParser
import Foundation
import PRBarCore

/// `prbar mailbox` (spec 2026-12-04-prbar-buzon-cli): the Buzón’s connection and my settings per charla. Writing,
/// drafts and new charlas stay with Claude and the Buzón’s MCP.
struct MailboxGroup: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mailbox", abstract: "The Buzón: its connection and your Claude’s settings per charla (Settings › Buzón).",
        discussion: "Writing turns, drafts and new charlas are done with Claude and the Buzón’s MCP, not here.",
        subcommands: [MailboxShow.self, MailboxURL.self, MailboxToken.self, MailboxCheck.self, MailboxClear.self,
                      MailboxList.self, MailboxOpen.self, MailboxAuto.self, MailboxResume.self, MailboxFolder.self])
}

/// Text of the Buzón’s states, in English like the rest of `prbar`.
enum MailboxText {
    static func connection(_ info: MailboxInfo) -> String {
        switch info.connection {
        case .notConfigured: "not set up"
        case .connecting: "connecting…"
        case .connected: "connected"
        case .offline: "offline" + (info.problem.map { " (\($0))" } ?? "")
        case .invalidToken: "token rejected"
        }
    }

    static func pausedReason(_ raw: String?) -> String {
        switch raw {
        case "objection": "objection"
        case "close_proposed": "close proposed"
        case "unsure": "a Claude isn’t sure"
        case "limit": "limit reached"
        case let other?: other
        case nil: "check it"
        }
    }

    /// The popover’s chip.
    static func status(_ charla: CharlaInfo) -> String {
        let text = switch charla.chip {
        case .reply: "Your turn to reply"
        case .confirm: "Your turn to confirm"
        case .auto: charla.autoTurn > 0 ? "Auto · turn \(charla.autoTurn) of \(charla.autoMaxTurns)"
                                        : "Auto · up to \(charla.autoMaxTurns) turns"
        case .paused: "Paused: \(pausedReason(charla.pausedReason))"
        case .answered: "Answered"
        case .closed: "Closed"
        case .autoFailed: "Your Claude couldn’t reply"
        }
        return charla.running ? text + " · replying…" : text
    }

    /// "Ale", "Ale and Mati", "Ale, Mati and Vicky".
    static func names(_ names: [String]) -> String {
        let shown = names.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        guard shown.count > 1 else { return shown.first ?? "" }
        return shown.dropLast().joined(separator: ", ") + " and " + shown.last!
    }
}

struct MailboxShow: RemoteCommand {
    static let configuration = CommandConfiguration(commandName: "show", abstract: "The Buzón’s server, who you are and the connection (never the token).")
    @OptionGroup var global: GlobalOptions
    func appCommand(confirmed: Bool) -> AppCommand { .mailboxShow }

    func render(_ result: JSONValue, _ output: Output) throws {
        let info: MailboxInfo = try result.decode()
        var rows = [("Server", info.serverURL ?? "not set"), ("Token saved", info.hasToken ? "yes" : "no"),
                    ("Connection", MailboxText.connection(info))]
        if let user = info.user { rows.append(("Connected as", user)) }
        if info.configured { rows.append(("Waiting for you", "\(info.waiting)")) }
        Render.pairs(rows, output)
        if !info.configured {
            output.line(output.paint(info.serverURL == nil ? "Set it up: `prbar mailbox url <URL>` and `prbar mailbox token`."
                                                           : "Save your token: `prbar mailbox token`.", .dim))
        } else if info.connection == .invalidToken {
            output.line(output.paint("The Buzón rejected the token: save a new one with `prbar mailbox token`.", .red))
        }
    }
}

struct MailboxURL: RemoteCommand {
    static let configuration = CommandConfiguration(commandName: "url", abstract: "Set the Buzón’s server URL (http or https).")
    @Argument(help: "The server, e.g. \(MailboxSettings.defaultServerURL).") var url: String
    @OptionGroup var global: GlobalOptions
    func appCommand(confirmed: Bool) -> AppCommand { .mailboxSetURL(url: url) }

    func render(_ result: JSONValue, _ output: Output) throws {
        let info: MailboxInfo = try result.decode()
        output.line(info.hasToken ? "Saved." : "Saved. Now save your token: `prbar mailbox token`.")
    }
}

/// How `prbar mailbox token` reads the token (public so tests can replace it). `true` = from stdin.
public enum MailboxTokenInput {
    nonisolated(unsafe) public static var read: (Bool) throws -> String = { fromStdin in
        let raw: String?
        if fromStdin {
            raw = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        } else if isatty(STDIN_FILENO) == 1 {
            raw = Prompt.secret("Buzón token: ")
        } else {
            throw CommandFailure(.invalidUsage, "Pass the token on stdin with --stdin.")
        }
        guard let token = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw CommandFailure(.invalidUsage, "No token.")
        }
        return token
    }
}

struct MailboxToken: RemoteCommand {
    static let configuration = CommandConfiguration(
        commandName: "token", abstract: "Save your Buzón token in the Keychain and test it (Guardar y probar).",
        discussion: "Asks for it without echo, or reads it from stdin with --stdin. It never goes on the command line and never comes back from PRBar.")
    @Flag(help: "Read the token from stdin.") var stdin = false
    @OptionGroup var global: GlobalOptions

    func appCommand(confirmed: Bool) throws -> AppCommand { .mailboxTokenSet(token: try MailboxTokenInput.read(stdin)) }

    func render(_ result: JSONValue, _ output: Output) throws {
        let check: MailboxCheckInfo = try result.decode()
        output.line("Saved. Connected as \(check.user).")
    }
}

struct MailboxCheck: RemoteCommand {
    static let configuration = CommandConfiguration(commandName: "check", abstract: "Test the connection (Probar conexión).")
    @OptionGroup var global: GlobalOptions
    func appCommand(confirmed: Bool) -> AppCommand { .mailboxCheck }

    func render(_ result: JSONValue, _ output: Output) throws {
        let check: MailboxCheckInfo = try result.decode()
        output.line("Connected as \(check.user).")
    }
}

struct MailboxClear: RemoteCommand {
    static let configuration = CommandConfiguration(
        commandName: "clear", abstract: "Delete the Buzón’s URL, token and context folders (Borrar configuración…).",
        discussion: "Asks in a terminal; without one it needs --yes.")
    @OptionGroup var global: GlobalOptions

    func confirmation(_ connection: AppConnection, _ output: Output) throws -> String? {
        "Delete the Buzón’s settings? The server URL, the token and the charlas’ context folders go away, and so does the Buzón icon."
    }

    func appCommand(confirmed: Bool) -> AppCommand { .mailboxClear(confirmed: confirmed) }
    func render(_ result: JSONValue, _ output: Output) throws { output.line("Buzón settings deleted.") }
}

struct MailboxList: RemoteCommand {
    static let configuration = CommandConfiguration(
        commandName: "list", abstract: "Your charlas, like the popover’s list (open ones by default).")
    @Flag(help: "Only those waiting for you (Te esperan).") var waiting = false
    @Flag(help: "Only the closed ones (Cerradas).") var closed = false
    @OptionGroup var global: GlobalOptions

    func validate() throws {
        guard !(waiting && closed) else { throw ValidationError("Pass --waiting or --closed, not both.") }
    }

    private var filter: MailboxListFilter? { waiting ? .waiting : closed ? .closed : nil }

    func appCommand(confirmed: Bool) -> AppCommand { .mailboxList(filter: filter) }

    func render(_ result: JSONValue, _ output: Output) throws {
        let charlas: [CharlaInfo] = try result.decode()
        guard !charlas.isEmpty else {
            output.line(waiting ? "No charlas waiting for you." : closed ? "No closed charlas." : "No open charlas.")
            return
        }
        output.table(["ID", "Charla", "With", "Status", "Updated"], charlas.map { charla in
            [charla.id, (charla.unread ? "• " : "") + Render.truncate(charla.title, 40),
             Render.truncate(MailboxText.names(charla.others), 24), MailboxText.status(charla),
             charla.updatedAt.map(Render.age) ?? ""]
        })
    }
}

struct MailboxOpen: RemoteCommand {
    static let configuration = CommandConfiguration(commandName: "open", abstract: "Show a charla in PRBar’s popover.")
    @Argument(help: "The charla’s id (`prbar mailbox list`).") var id: String
    @OptionGroup var global: GlobalOptions
    func appCommand(confirmed: Bool) -> AppCommand { .mailboxOpen(id: id) }

    func render(_ result: JSONValue, _ output: Output) throws {
        let info: MailboxOpenInfo = try result.decode()
        output.line(info.shown ? "Showing “\(info.charla.title)”."
                               : "Selected “\(info.charla.title)”. Click PRBar in the menu bar to see it.")
    }
}

struct MailboxAuto: RemoteCommand {
    static let configuration = CommandConfiguration(
        commandName: "auto", abstract: "Your Claude’s auto-reply in a charla (Auto-respuesta).",
        discussion: """
        --max: up to how many automatic turns in a row (1–20). --pause: exactly the pauses you want, comma-separated: \
        objection (a new objection), close (someone proposes closing), unsure (your Claude isn’t sure), or none. \
        What you don’t pass stays as it is.
        """)
    @Argument(help: "The charla’s id (`prbar mailbox list`).") var id: String
    @Argument(help: "on or off.") var value: OnOff
    @Option(name: .customLong("max"), help: "Maximum automatic turns (1–20).") var max: Int?
    @Option(name: .customLong("pause"), help: "objection,close,unsure or none.") var pause: String?
    @OptionGroup var global: GlobalOptions

    static func pauses(_ text: String) throws -> [MailboxPauseName] {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        if parts == ["none"] { return [] }
        var pauses: [MailboxPauseName] = []
        for part in parts {
            guard let pause = MailboxPauseName(rawValue: part) else {
                throw CommandFailure(.invalidUsage, "Unknown pause “\(part)”: objection, close, unsure or none.")
            }
            if !pauses.contains(pause) { pauses.append(pause) }
        }
        guard !pauses.isEmpty else { throw CommandFailure(.invalidUsage, "--pause needs objection, close, unsure or none.") }
        return pauses
    }

    func validate() throws {
        let range = MailboxAutoSettings.maxTurnsRange
        if let max, !range.contains(max) {
            throw ValidationError("--max goes from \(range.lowerBound) to \(range.upperBound).")
        }
        do {
            _ = try pause.map(Self.pauses)
        } catch let failure as CommandFailure {
            throw ValidationError(failure.message)
        }
    }

    func appCommand(confirmed: Bool) throws -> AppCommand {
        .mailboxAuto(id: id, enabled: value.isOn, maxTurns: max, pauses: try pause.map(Self.pauses))
    }

    func render(_ result: JSONValue, _ output: Output) throws {
        let info: CharlaAutoInfo = try result.decode()
        guard info.enabled else {
            output.line("Auto off in “\(info.title)”.")
            return
        }
        let pauses = info.pauses.isEmpty ? "never pauses" : "pauses on " + info.pauses.map(\.rawValue).joined(separator: ", ")
        output.line("Auto on in “\(info.title)”: up to \(info.maxTurns) turns, \(pauses).")
    }
}

struct MailboxResume: RemoteCommand {
    static let configuration = CommandConfiguration(commandName: "resume", abstract: "Resume a paused charla (Reanudar).")
    @Argument(help: "The charla’s id (`prbar mailbox list`).") var id: String
    @OptionGroup var global: GlobalOptions
    func appCommand(confirmed: Bool) -> AppCommand { .mailboxResume(id: id) }

    func render(_ result: JSONValue, _ output: Output) throws {
        let charla: CharlaInfo = try result.decode()
        output.line("Resumed “\(charla.title)”: \(MailboxText.status(charla)).")
    }
}

struct MailboxFolder: RemoteCommand {
    static let configuration = CommandConfiguration(
        commandName: "folder", abstract: "The local folder your Claude may read in a charla (read only).",
        discussion: "Only on this Mac: the Buzón never sees it.")
    @Argument(help: "The charla’s id (`prbar mailbox list`).") var id: String
    @Argument(help: "A folder (relative paths and ~ are fine).") var path: String?
    @Flag(help: "Remove the charla’s folder.") var clear = false
    @OptionGroup var global: GlobalOptions

    func validate() throws {
        guard (path != nil) != clear else { throw ValidationError("Pass a folder or --clear.") }
    }

    func appCommand(confirmed: Bool) -> AppCommand { .mailboxFolder(id: id, path: clear ? nil : path.map(absolutePath)) }

    func render(_ result: JSONValue, _ output: Output) throws {
        let info: MailboxFolderInfo = try result.decode()
        output.line(info.contextFolder.map { "Context folder: \($0)" } ?? "No context folder.")
    }
}
