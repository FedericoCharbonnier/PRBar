import ArgumentParser
import Foundation
import PRBarCLIKit
import PRBarCore

/// `prbar mailbox` (spec 2026-12-04-prbar-buzon-cli): parsing, and the commands through a real socket with `FakeActions`.
enum MailboxCLITests {
    @MainActor
    private final class Server {
        let url: URL
        let fake = FakeActions()
        let server: CommandServer

        init() throws {
            url = try shortSocketURL()
            let fake = fake
            server = CommandServer(socketURL: url, appVersion: "9.9.9") { command, events in
                await CommandDispatcher.run(command, on: fake, events: events)
            }
            try server.start()
        }
    }

    private final class Captured: @unchecked Sendable {
        var out = ""
        var err = ""
        var questions: [String] = []
    }

    private static func runRemote<C: RemoteCommand>(_ command: C, _ environment: CLIEnvironment) throws {
        try CLIRunner.run(command, environment: environment)
    }

    private static func cli(_ arguments: [String], socket: URL, interactive: Bool = false, answer: Bool = true) async throws
        -> (code: Int32, out: String, err: String, questions: [String]) {
        let captured = Captured()
        let code = try await Task.detached { () -> Int32 in
            guard let command = try PRBarCommand.parseAsRoot(arguments) as? any RemoteCommand else {
                throw TestFailure(description: "no remoto")
            }
            let terminal = interactive ? Terminal(stdinIsTTY: true, stdoutIsTTY: true, colors: false) : .plain
            let environment = CLIEnvironment(terminal: terminal, out: { captured.out += $0 }, err: { captured.err += $0 },
                                             connect: { try AppConnection.connect(socketURL: socket) },
                                             ask: { captured.questions.append($0); return answer })
            do {
                try runRemote(command, environment)
                return 0
            } catch let exit as ExitCode {
                return exit.rawValue
            }
        }.value
        return (code, captured.out, captured.err, captured.questions)
    }

    private static func parse(_ arguments: [String]) throws -> AppCommand {
        guard let command = try PRBarCommand.parseAsRoot(arguments) as? any RemoteCommand else {
            throw TestFailure(description: "\(arguments) no es remoto")
        }
        return try command.appCommand(confirmed: arguments.contains("--yes"))
    }

    private static func rejects(_ arguments: [String]) -> Bool {
        (try? parse(arguments)) == nil
    }

    static let cases: [TestCase] = [
        TestCase("mailbox cli: cada subcomando arma su AppCommand") {
            MailboxTokenInput.read = { stdin in stdin ? "tok-from-stdin" : "tok-typed" }
            try expectEqual(try parse(["mailbox", "show"]), .mailboxShow)
            try expectEqual(try parse(["mailbox", "url", "https://buzon.example.com"]), .mailboxSetURL(url: "https://buzon.example.com"))
            try expectEqual(try parse(["mailbox", "token", "--stdin"]), .mailboxTokenSet(token: "tok-from-stdin"))
            try expectEqual(try parse(["mailbox", "token"]), .mailboxTokenSet(token: "tok-typed"))
            try expectEqual(try parse(["mailbox", "check"]), .mailboxCheck)
            try expectEqual(try parse(["mailbox", "clear"]), .mailboxClear(confirmed: false))
            try expectEqual(try parse(["mailbox", "clear", "--yes"]), .mailboxClear(confirmed: true))
            try expectEqual(try parse(["mailbox", "list"]), .mailboxList(filter: nil))
            try expectEqual(try parse(["mailbox", "list", "--waiting", "--json"]), .mailboxList(filter: .waiting))
            try expectEqual(try parse(["mailbox", "list", "--closed"]), .mailboxList(filter: .closed))
            try expectEqual(try parse(["mailbox", "open", "c-abc123"]), .mailboxOpen(id: "c-abc123"))
            try expectEqual(try parse(["mailbox", "auto", "c-abc123", "on"]),
                            .mailboxAuto(id: "c-abc123", enabled: true, maxTurns: nil, pauses: nil))
            try expectEqual(try parse(["mailbox", "auto", "c-abc123", "off", "--max", "20", "--pause", "unsure, objection,unsure"]),
                            .mailboxAuto(id: "c-abc123", enabled: false, maxTurns: 20, pauses: [.unsure, .objection]))
            try expectEqual(try parse(["mailbox", "auto", "c-abc123", "on", "--pause", "none"]),
                            .mailboxAuto(id: "c-abc123", enabled: true, maxTurns: nil, pauses: []))
            try expectEqual(try parse(["mailbox", "auto", "c-abc123", "on", "--max", "1", "--pause", "close"]),
                            .mailboxAuto(id: "c-abc123", enabled: true, maxTurns: 1, pauses: [.close]))
            try expectEqual(try parse(["mailbox", "resume", "c-abc123"]), .mailboxResume(id: "c-abc123"))
            try expectEqual(try parse(["mailbox", "folder", "c-abc123", "/srv/notes"]), .mailboxFolder(id: "c-abc123", path: "/srv/notes"))
            try expectEqual(try parse(["mailbox", "folder", "c-abc123", "--clear"]), .mailboxFolder(id: "c-abc123", path: nil))
            // A relative folder is made absolute here: the app doesn't share the CLI's current directory.
            guard case .mailboxFolder(_, let relative?) = try parse(["mailbox", "folder", "c-1", "notes"]) else {
                throw TestFailure(description: "sin ruta")
            }
            try expect(relative.hasPrefix("/") && relative.hasSuffix("/notes"), relative)
        },
        TestCase("mailbox cli: validaciones (exit 2)") {
            for arguments in [["mailbox", "auto", "c-1", "on", "--max", "0"], ["mailbox", "auto", "c-1", "on", "--max", "21"],
                              ["mailbox", "auto", "c-1", "maybe"], ["mailbox", "auto", "c-1", "on", "--pause", "sometimes"],
                              ["mailbox", "auto", "c-1", "on", "--pause", ","], ["mailbox", "auto", "c-1"],
                              ["mailbox", "list", "--waiting", "--closed"], ["mailbox", "folder", "c-1"],
                              ["mailbox", "folder", "c-1", "/tmp", "--clear"], ["mailbox", "url"], ["mailbox", "open"]] {
                try expect(rejects(arguments), "\(arguments) debería fallar")
            }
            MailboxTokenInput.read = { _ in throw CommandFailure(.invalidUsage, "No token.") }
            try expect(rejects(["mailbox", "token", "--stdin"]))
        },
        TestCase("mailbox cli: show y list por el socket (texto y --json)") { try await showAndList() },
        TestCase("mailbox cli: token, check, url, auto, resume, folder y open muestran el resultado; el token nunca sale") {
            try await actions()
        },
        TestCase("mailbox cli: clear pregunta en una terminal; sin terminal pide --yes (exit 4); no → 130") { try await clear() },
        TestCase("mailbox cli: errores de la app → exit codes") { try await exitCodes() },
    ]

    @MainActor
    private static func showAndList() async throws {
        let s = try Server()
        defer { s.server.stop() }
        let show = try await cli(["mailbox", "show"], socket: s.url)
        try expectEqual(show.code, 0)
        for text in ["Server:", "https://buzon.example.com", "Token saved:", "Connection:", "connected", "Connected as:", "fede",
                     "Waiting for you:", "2"] {
            try expect(show.out.contains(text), "falta \(text) en:\n\(show.out)")
        }
        try expect(!show.out.contains("tok"), show.out)

        s.fake.mailboxInfo = MailboxInfo(serverURL: nil, hasToken: false, configured: false, connection: .notConfigured)
        let empty = try await cli(["mailbox", "show"], socket: s.url)
        try expect(empty.out.contains("not set up") && empty.out.contains("prbar mailbox url"), empty.out)
        s.fake.mailboxInfo = MailboxInfo(serverURL: "https://b.example.com", hasToken: true, configured: true, connection: .invalidToken)
        let rejected = try await cli(["mailbox", "show"], socket: s.url)
        try expect(rejected.out.contains("token rejected") && rejected.out.contains("prbar mailbox token"), rejected.out)

        let list = try await cli(["mailbox", "list"], socket: s.url)
        try expectEqual(list.code, 0)
        try expectEqual(s.fake.calls.last, "mailboxList -")
        let lines = list.out.split(separator: "\n").map(String.init)
        try expect(lines.first?.contains("ID") == true && lines.first?.contains("Status") == true, list.out)
        try expect(list.out.contains("c-abc123") && list.out.contains("• Caché de sesiones") && list.out.contains("Your turn to reply"), list.out)
        try expect(list.out.contains("Ale and Mati") && list.out.contains("Auto · turn 2 of 10 · replying…"), list.out)
        try expect(list.out.contains("Paused: limit reached"), list.out)

        _ = try await cli(["mailbox", "list", "--waiting"], socket: s.url)
        try expectEqual(s.fake.calls.last, "mailboxList waiting")
        s.fake.mailboxCharlas = []
        let none = try await cli(["mailbox", "list", "--waiting"], socket: s.url)
        try expectEqual(none.out, "No charlas waiting for you.\n")

        s.fake.mailboxCharlas = FakeMailbox.charlas
        let json = try await cli(["mailbox", "list", "--json"], socket: s.url)
        try expectEqual(json.code, 0)
        let object = try JSONSerialization.jsonObject(with: Data(json.out.utf8)) as? [String: Any]
        try expectEqual(object?["schemaVersion"] as? Int, 1)
        let data = object?["data"] as? [[String: Any]] ?? []
        try expectEqual(data.count, 3)
        try expectEqual(data[0]["id"] as? String, "c-abc123")
        try expectEqual(data[0]["chip"] as? String, "reply")
        try expectEqual(data[0]["waitingOnMe"] as? Bool, true)
        try expectEqual(data[2]["pausedReason"] as? String, "limit")
        let showJSON = try await cli(["mailbox", "show", "--json"], socket: s.url)
        try expect(showJSON.out.contains(#""connection" : "invalidToken""#), showJSON.out)
    }

    @MainActor
    private static func actions() async throws {
        let s = try Server()
        defer { s.server.stop() }
        MailboxTokenInput.read = { _ in "tok-secret-123" }
        let token = try await cli(["mailbox", "token", "--stdin"], socket: s.url)
        try expectEqual(token.code, 0)
        try expectEqual(token.out, "Saved. Connected as fede.\n")
        try expectEqual(s.fake.calls.last, "mailboxTokenSet 14")
        let tokenJSON = try await cli(["mailbox", "token", "--stdin", "--json"], socket: s.url)
        try expect(!tokenJSON.out.contains("tok-secret") && tokenJSON.out.contains(#""user" : "fede""#), tokenJSON.out)

        let check = try await cli(["mailbox", "check"], socket: s.url)
        try expectEqual(check.out, "Connected as fede.\n")

        let url = try await cli(["mailbox", "url", "https://buzon.example.com"], socket: s.url)
        try expectEqual(url.out, "Saved.\n")
        try expectEqual(s.fake.calls.last, "mailboxSetURL https://buzon.example.com")
        s.fake.mailboxInfo.hasToken = false
        let urlNoToken = try await cli(["mailbox", "url", "https://buzon.example.com"], socket: s.url)
        try expect(urlNoToken.out.contains("prbar mailbox token"), urlNoToken.out)

        let on = try await cli(["mailbox", "auto", "c-abc123", "on", "--max", "5", "--pause", "objection"], socket: s.url)
        try expectEqual(on.out, "Auto on in “Caché de sesiones”: up to 5 turns, pauses on objection.\n")
        try expectEqual(s.fake.calls.last, "mailboxAuto c-abc123 true max=5 pauses=objection")
        let never = try await cli(["mailbox", "auto", "c-abc123", "on", "--pause", "none"], socket: s.url)
        try expectEqual(never.out, "Auto on in “Caché de sesiones”: up to 10 turns, never pauses.\n")
        let off = try await cli(["mailbox", "auto", "c-abc123", "off"], socket: s.url)
        try expectEqual(off.out, "Auto off in “Caché de sesiones”.\n")
        try expectEqual(s.fake.calls.last, "mailboxAuto c-abc123 false max=- pauses=-")

        let resume = try await cli(["mailbox", "resume", "c-abc123"], socket: s.url)
        try expectEqual(resume.out, "Resumed “Caché de sesiones”: Your turn to reply.\n")

        let folder = try await cli(["mailbox", "folder", "c-abc123", "/srv/notes"], socket: s.url)
        try expectEqual(folder.out, "Context folder: /srv/notes\n")
        let cleared = try await cli(["mailbox", "folder", "c-abc123", "--clear"], socket: s.url)
        try expectEqual(cleared.out, "No context folder.\n")

        let open = try await cli(["mailbox", "open", "c-abc123"], socket: s.url)
        try expectEqual(open.out, "Showing “Caché de sesiones”.\n")
        s.fake.popoverShown = false
        let hidden = try await cli(["mailbox", "open", "c-abc123"], socket: s.url)
        try expect(hidden.out.contains("Click PRBar in the menu bar"), hidden.out)
    }

    @MainActor
    private static func clear() async throws {
        let s = try Server()
        defer { s.server.stop() }
        let script = try await cli(["mailbox", "clear"], socket: s.url)
        try expectEqual(script.code, CLIExit.confirmationRequired)
        try expect(script.err.contains("--yes"), script.err)
        try expect(!s.fake.calls.contains("mailboxClear"), "\(s.fake.calls)")
        let no = try await cli(["mailbox", "clear"], socket: s.url, interactive: true, answer: false)
        try expectEqual(no.code, CLIExit.cancelled)
        try expect(no.questions.first?.contains("Delete the Buzón’s settings?") == true, "\(no.questions)")
        try expect(!s.fake.calls.contains("mailboxClear"), "\(s.fake.calls)")
        let yes = try await cli(["mailbox", "clear"], socket: s.url, interactive: true, answer: true)
        try expectEqual(yes.code, 0)
        try expectEqual(yes.out, "Buzón settings deleted.\n")
        try expectEqual(s.fake.calls.last, "mailboxClear")
        let flag = try await cli(["mailbox", "clear", "--yes"], socket: s.url)
        try expectEqual(flag.code, 0)
        try expect(flag.questions.isEmpty)
    }

    @MainActor
    private static func exitCodes() async throws {
        let s = try Server()
        defer { s.server.stop() }
        let cases: [(CommandFailure, Int32)] = [
            (CommandFailure(.invalidState, MailboxStore.notConfiguredMessage), CLIExit.invalidState),
            (CommandFailure(.notFound, "No charla “c-x”."), CLIExit.notFound),
            (CommandFailure(.invalidUsage, "“x” isn’t a folder."), CLIExit.usage),
            (CommandFailure(.failed, "Can’t reach the Buzón."), CLIExit.generalError),
        ]
        for (failure, code) in cases {
            s.fake.failure = failure
            let result = try await cli(["mailbox", "auto", "c-x", "on"], socket: s.url)
            try expectEqual(result.code, code)
            try expect(result.err.contains(failure.message), result.err)
        }
    }
}
