import Foundation
import PRBarCore

private let repoRef = RepoRef(owner: "o", name: "r")
private let sha1 = String(repeating: "1", count: 40)
private let sha2 = String(repeating: "2", count: 40)

/// git aislado de la configuración global y del sistema, con identidad para los commits.
private let gitEnvironment = [
    "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_AUTHOR_NAME": "PRBar Tests", "GIT_AUTHOR_EMAIL": "tests@prbar.invalid",
    "GIT_COMMITTER_NAME": "PRBar Tests", "GIT_COMMITTER_EMAIL": "tests@prbar.invalid",
]

/// Un remoto bare temporal (`remote.git`) con la rama `feature/7`; `local`, el clone del "usuario"; y `work`, un
/// worktree separado (detached) de PRBar con un commit nuevo sin pushear (el "fix"). Nunca toca los repos del usuario.
private struct PushRepo {
    let base: URL
    var remote: URL { base.appendingPathComponent("remote.git", isDirectory: true) }
    var local: URL { base.appendingPathComponent("local", isDirectory: true) }
    var work: URL { base.appendingPathComponent("local-worktrees/r-7-respond-0a1b2c3d", isDirectory: true) }
    /// El commit de `feature/7` en el remoto cuando se "analizó" (`startHeadOid`).
    let start: String

    static func make() throws -> PushRepo {
        let base = URL(fileURLWithPath: realPath(try temporaryDirectory().path), isDirectory: true)
        let remote = base.appendingPathComponent("remote.git", isDirectory: true)
        let local = base.appendingPathComponent("local", isDirectory: true)
        try TempGitRepo.run(base, ["init", "-q", "--bare", "-b", "main", remote.path])
        try TempGitRepo.run(base, ["init", "-q", "-b", "feature/7", local.path])
        try Data("hola\n".utf8).write(to: local.appendingPathComponent("README.md"))
        try TempGitRepo.run(local, ["add", "-A"])
        try TempGitRepo.run(local, ["commit", "-q", "-m", "base"])
        try TempGitRepo.run(local, ["remote", "add", "origin", remote.path])
        try TempGitRepo.run(local, ["push", "-q", "origin", "HEAD:refs/heads/feature/7"])
        let start = try TempGitRepo.run(local, ["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = PushRepo(base: base, start: start)
        try TempGitRepo.run(local, ["update-ref", "refs/prbar/respond-7-0a1b2c3d", start])
        try TempGitRepo.run(local, ["worktree", "add", "-q", "--detach", repo.work.path, start])
        try repo.write("README.md", "hola\nfix\n")
        try TempGitRepo.run(repo.work, ["commit", "-q", "-am", "fix"])
        return repo
    }

    func remove() { try? FileManager.default.removeItem(at: base) }

    func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: work.appendingPathComponent(name))
    }

    func head(_ dir: URL) throws -> String {
        try TempGitRepo.run(dir, ["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func remoteHead() throws -> String {
        try TempGitRepo.run(remote, ["rev-parse", "refs/heads/feature/7"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Un pre-push en `.git/hooks` del clone (los hooks del usuario) que deja `marker` y sale con `status`.
    func installPrePush(marker: URL, status: Int) throws {
        let hook = local.appendingPathComponent(".git/hooks/pre-push")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho corrio > '\(marker.path)'\necho 'pre-push dice que no' >&2\nexit \(status)\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
    }

    func draft() -> RespondDraft {
        RespondDraft(prID: "PR_7", repo: repoRef, number: 7, title: "PR 7", url: URL(string: "https://github.com/o/r/pull/7")!,
                     headRef: "feature/7", account: "me",
                     worktree: ResolvedWorktree(path: work.path, origin: .dedicated, localPath: local.path, ref: "refs/prbar/respond-7-0a1b2c3d"),
                     startHeadOid: start, items: [])
    }

    /// El resultado tal como lo deja `FixImplementer`: el HEAD que vio el usuario y la huella de git de ese momento.
    func result() async throws -> RespondResult {
        RespondResult(items: [], diffStat: "", tests: nil, headOid: try head(work),
                      gitIntegrity: try await publisher().integrity(of: work))
    }
}

/// Escribe (o agrega al final de) un archivo, creando sus carpetas.
private func writeFile(_ url: URL, _ text: String, append: Bool = false) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let old = append ? ((try? String(contentsOf: url, encoding: .utf8)) ?? "") : ""
    try Data((old + text).utf8).write(to: url)
}

private func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}

private func feedback(_ id: String, kind: FeedbackItem.Kind, databaseID: Int, author: String = "ana",
                      body: String = "Cambiá esto.") -> FeedbackItem {
    FeedbackItem(
        id: id, kind: kind, path: kind == .thread ? "README.md" : nil, line: kind == .thread ? 1 : nil, isOutdated: false,
        comments: [FeedbackComment(databaseID: databaseID, author: author, isBot: false, body: body, createdAt: t0,
                                   url: URL(string: "https://github.com/o/r/pull/7#discussion_r\(databaseID)")!)])
}

private func respondItem(_ feedback: FeedbackItem) -> RespondItem {
    RespondItem(feedback: feedback, assessment: "Tiene razón.", action: .fixAndReply, fixPlan: "plan", reply: "")
}

private let threadA = respondItem(feedback("thread:A", kind: .thread, databaseID: 101))
private let threadB = respondItem(feedback("thread:B", kind: .thread, databaseID: 102))
private let reviewR = respondItem(feedback("review:55", kind: .reviewBody, databaseID: 55, author: "beto",
                                           body: "Faltan tests.\nY también docs."))
private let threadC = respondItem(feedback("thread:C", kind: .thread, databaseID: 103))

private func draft(path: String = "/tmp/wt", headRef: String = "feature/7", origin: ResolvedWorktree.Origin = .dedicated,
                   items: [RespondItem] = [threadA, threadB, reviewR, threadC]) -> RespondDraft {
    RespondDraft(prID: "PR_7", repo: repoRef, number: 7, title: "PR 7", url: URL(string: "https://github.com/o/r/pull/7")!,
                 headRef: headRef, account: "me",
                 worktree: ResolvedWorktree(path: path, origin: origin, localPath: "/repos/r", ref: "refs/prbar/respond-7-0a1b2c3d"),
                 startHeadOid: String(repeating: "0", count: 40), items: items, language: PRLanguage(code: "es"))
}

private func selection(reply: Bool = true, text: String = "") -> RespondSelection {
    RespondSelection(implement: true, fixPlan: "plan", reply: reply, replyText: text)
}

private let selections: [String: RespondSelection] = [
    "thread:A": selection(),
    // Una respuesta pura (sin fix): sale aunque el resultado no tenga commit (spec HR.1).
    "thread:B": RespondSelection(implement: false, fixPlan: "", reply: true, replyText: "Gracias, lo dejo así a propósito."),
    "review:55": selection(text: "Agregados."),
    "thread:C": selection(),
]

private let result = RespondResult(items: [
    ItemResult(id: "thread:A", status: .committed, commit: sha1, summary: "ok"),
    ItemResult(id: "thread:B", status: .noChanges, commit: nil, summary: "nada"),
    ItemResult(id: "review:55", status: .committed, commit: sha2, summary: "ok"),
    ItemResult(id: "thread:C", status: .failed, commit: nil, summary: "falló"),
], diffStat: "", tests: nil)

private let expectedA = FakeFeedbackAPI.Post.reply(commentID: 101, body: "Arreglado en https://github.com/o/r/commit/\(sha1).")
private let expectedB = FakeFeedbackAPI.Post.reply(commentID: 102, body: "Gracias, lo dejo así a propósito.")
private let expectedR = FakeFeedbackAPI.Post.issue(
    body: "@beto\n\n> Faltan tests.\n\nArreglado en https://github.com/o/r/commit/\(sha2). Agregados.")

/// `originMatches`: los remotos de los tests son carpetas locales; el chequeo real se prueba aparte.
private func publisher(_ api: GitHubAPI = FakeFeedbackAPI(), runner: ProcessRunning = SystemProcessRunner(),
                       originMatches: @escaping @Sendable (String, RepoRef) -> Bool = { _, _ in true }) -> RespondPublisher {
    RespondPublisher(runner: runner, gitPath: TempGitRepo.git, api: api, environment: gitEnvironment, originMatches: originMatches)
}

private func respondMessage(_ error: Error) throws -> String {
    guard case .respond(let message)? = error as? PRBarError else {
        throw TestFailure(description: "error inesperado: \(error)")
    }
    return message
}

enum RespondPublisherTests {
    static let cases: [TestCase] = [
        TestCase("respond publisher: replyText in all 4 combinations, in the PR's language") {
            let es = PRLanguage(code: "es")
            let withText = RespondSelection(implement: true, fixPlan: "", reply: true, replyText: "  Gracias.  ")
            let empty = RespondSelection(implement: true, fixPlan: "", reply: true, replyText: " \n")
            try expectEqual(RespondPublisher.replyText(selection: withText, commit: sha1, repo: repoRef, language: es),
                            "Arreglado en https://github.com/o/r/commit/\(sha1). Gracias.")
            try expectEqual(RespondPublisher.replyText(selection: empty, commit: sha1, repo: repoRef, language: es),
                            "Arreglado en https://github.com/o/r/commit/\(sha1).")
            try expectEqual(RespondPublisher.replyText(selection: withText, commit: nil, repo: repoRef, language: es), "Gracias.")
            try expectEqual(RespondPublisher.replyText(selection: empty, commit: nil, repo: repoRef, language: es), nil)
        },
        TestCase("respond publisher: replyText uses English for an English PR") {
            let empty = RespondSelection(implement: true, fixPlan: "", reply: true, replyText: "")
            try expectEqual(RespondPublisher.replyText(selection: empty, commit: sha1, repo: repoRef, language: .english),
                            "Fixed in https://github.com/o/r/commit/\(sha1).")
            let thanks = RespondSelection(implement: true, fixPlan: "", reply: true, replyText: "Obrigado.")
            try expectEqual(RespondPublisher.replyText(selection: thanks, commit: sha1, repo: repoRef, language: PRLanguage(code: "pt")),
                            "Corrigido em https://github.com/o/r/commit/\(sha1). Obrigado.")
        },
        TestCase("respond publisher: push del sha revisado con los argumentos exactos: lease en startHeadOid, sin --force, --no-verify ni hooksPath") {
            let reviewed = String(repeating: "a", count: 40)
            let handler: (String, [String]) -> ProcessResult = { _, args in
                if args.contains("check-ref-format") { return ok("feature/7\n") }
                if args.contains("--git-dir") { return ok("/nonexistent/gitdir\n/nonexistent/common\n") }
                if args.contains("get-url") { return ok("git@github.com:o/r.git\n") }
                if args.contains("rev-parse") { return ok(reviewed + "\n") }
                return ok("")
            }
            let integrity = try await publisher(runner: FakeProcessRunner(handler)).integrity(of: URL(fileURLWithPath: "/tmp/wt"))
            let result = RespondResult(items: [], diffStat: "", tests: nil, headOid: reviewed, gitIntegrity: integrity)
            let runner = FakeProcessRunner(handler)
            try await publisher(runner: runner, originMatches: { WorktreeResolver.originMatches($0, repo: $1) }).push(draft: draft(path: "/tmp/wt"), result: result)
            let calls = runner.calls
            let push = try calls.last(where: { $0.arguments.contains("push") }) ?? { throw TestFailure(description: "sin push") }()
            // After the push, the run's ref moves to the pushed sha (kept folders don't look unpushed).
            try expectEqual(calls.last?.arguments.suffix(3), ["update-ref", "refs/prbar/respond-7-0a1b2c3d", reviewed])
            try expectEqual(push.arguments, ["-C", "/tmp/wt", "-c", "core.fsmonitor=false", "-c", "submodule.recurse=false",
                                             "-c", "core.untrackedCache=false", "-c", "maintenance.auto=false", "-c", "gc.auto=0", "push",
                                             "--force-with-lease=refs/heads/feature/7:\(String(repeating: "0", count: 40))", "origin", "\(reviewed):refs/heads/feature/7"])
            try expectEqual(push.timeout, RespondPublisher.pushTimeout)
            try expect(calls.allSatisfy { $0.executable == TempGitRepo.git })
            try expect(calls.allSatisfy { $0.environment?["GIT_TERMINAL_PROMPT"] == "0" })
            // Lo de antes del push: todo endurecido (salvo check-ref-format, que no mira ningún repo).
            let beforePush = calls.prefix { !$0.arguments.contains("push") }
            let verbs = beforePush.map { call in
                call.arguments.contains("check-ref-format") ? "check-ref-format" : call.arguments.dropFirst(2 + GitHardening.arguments.count).first ?? ""
            }
            try expectEqual(verbs, ["check-ref-format", "rev-parse", "config", "remote", "rev-parse", "merge-base"])
            for call in beforePush where !call.arguments.contains("check-ref-format") {
                try expectEqual(Array(call.arguments.dropFirst(2).prefix(GitHardening.arguments.count)), GitHardening.arguments)
            }
            let flat = push.arguments
            // The lease is the only "force": the push still has to be a fast-forward from exactly `startHeadOid`.
            try expect(!flat.contains { ($0.hasPrefix("--force") && !$0.hasPrefix("--force-with-lease=")) || $0 == "-f"
                || $0 == "--no-verify" || $0.contains("hooksPath") }, "\(flat)")
            try expect(!flat.contains { $0.hasPrefix("+") || $0.contains(":+") || $0.hasPrefix("HEAD") })
        },
        TestCase("respond publisher: un push que falla o se corta con la rama ya en lo revisado cuenta como pusheado (M6)") {
            let reviewed = String(repeating: "a", count: 40)
            try expect(RespondPublisher.pushTimeout >= 30 * 60, "un pre-push con tests largos no tiene que cortarse")
            for (remote, expectSuccess) in [(reviewed, true), (String(repeating: "b", count: 40), false)] {
                for timedOut in [false, true] {
                    let handler: (String, [String]) -> ProcessResult = { _, args in
                        if args.contains("check-ref-format") { return ok("feature/7\n") }
                        if args.contains("--git-dir") { return ok("/nonexistent/gitdir\n/nonexistent/common\n") }
                        if args.contains("get-url") { return ok("git@github.com:o/r.git\n") }
                        if args.contains("rev-parse") { return ok(reviewed + "\n") }
                        if args.contains("ls-remote") { return ok("\(remote)\trefs/heads/feature/7\n") }
                        if args.contains("push") {
                            return ProcessResult(status: 1, stdout: "", stderr: "! [rejected] (stale info)")
                        }
                        return ok("")
                    }
                    let integrity = try await publisher(runner: FakeProcessRunner(handler)).integrity(of: URL(fileURLWithPath: "/tmp/wt"))
                    let result = RespondResult(items: [], diffStat: "", tests: nil, headOid: reviewed, gitIntegrity: integrity)
                    let runner = PushTimingOutRunner(inner: FakeProcessRunner(handler), timesOut: timedOut)
                    let push = { try await publisher(runner: runner, originMatches: { WorktreeResolver.originMatches($0, repo: $1) })
                        .push(draft: draft(path: "/tmp/wt"), result: result) }
                    if expectSuccess {
                        try await push()
                    } else {
                        _ = try await expectThrows { try await push() }
                    }
                }
            }
            try expectEqual(RespondPublisher.remoteHead(fromLsRemote: "\(reviewed)\trefs/heads/feature/7\n", headRef: "feature/7"), reviewed)
            try expectEqual(RespondPublisher.remoteHead(fromLsRemote: "\(reviewed)\trefs/heads/other\n", headRef: "feature/7"), nil)
        },
        TestCase("respond publisher: una rama inválida, un worktree que no es de PRBar o un resultado sin sha no llegan al push") {
            for bad in ["--upload-pack=x", "a..b", "HEAD", "con espacio", ""] {
                let runner = FakeProcessRunner { _, _ in ok("\(bad)\n") }
                let error = try await expectThrows {
                    try await publisher(runner: runner).push(draft: draft(headRef: bad), result: result)
                }
                try expect(try respondMessage(error).contains("isn't valid"))
                try expect(!runner.calls.contains { $0.arguments.contains("push") }, bad)
            }
            for (origin, headOid) in [(ResolvedWorktree.Origin.mainClone, sha1), (.existingWorktree, sha1), (.created, sha1),
                                      (.dedicated, nil), (.dedicated, "HEAD")] {
                let runner = FakeProcessRunner { _, args in ok(args.contains("check-ref-format") ? "feature/7\n" : "") }
                let stale = RespondResult(items: [], diffStat: "", tests: nil, headOid: headOid, gitIntegrity: "x")
                let error = try await expectThrows { try await publisher(runner: runner).push(draft: draft(origin: origin), result: stale) }
                try expect(try respondMessage(error).contains("Analyze the PR again"))
                try expect(!runner.calls.contains { $0.arguments.contains("push") })
            }
        },
        TestCase("respond publisher: push real del sha revisado a un remoto bare, con el pre-push del usuario") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let marker = repo.base.appendingPathComponent("hook-ran")
            try repo.installPrePush(marker: marker, status: 0)
            let result = try await repo.result()
            try await publisher().push(draft: repo.draft(), result: result)
            try expectEqual(try repo.remoteHead(), result.headOid)
            try expect(FileManager.default.fileExists(atPath: marker.path), "el pre-push del usuario tiene que correr")
        },
        TestCase("respond publisher: after the push the run's ref moves to the pushed sha (not unpushed once the branch is gone)") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let result = try await repo.result()
            try await publisher().push(draft: repo.draft(), result: result)
            let atRef = try TempGitRepo.run(repo.local, ["rev-parse", "refs/prbar/respond-7-0a1b2c3d"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try expectEqual(atRef, result.headOid)
            // The PR merged and its branch was deleted; `fetch --prune` drops `origin/feature/7`.
            try TempGitRepo.run(repo.remote, ["update-ref", "-d", "refs/heads/feature/7"])
            try TempGitRepo.run(repo.local, ["fetch", "-q", "--prune", "origin"])
            let resolver = WorktreeResolver(runner: SystemProcessRunner(), gitPath: TempGitRepo.git, environment: gitEnvironment)
            let afterPush = await resolver.unpushedWork(repo.work.path)
            try expectEqual(afterPush, nil)
            // A commit the user adds later in the terminal still counts.
            try repo.write("README.md", "hola\nfix\nlater\n")
            try TempGitRepo.run(repo.work, ["commit", "-q", "-am", "later"])
            let later = await resolver.unpushedWork(repo.work.path)
            try expectEqual(later, "has 1 unpushed commit")
        },
        TestCase("respond publisher: si la rama del remoto ya no está en startHeadOid (rebobinada o borrada), no se pushea") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let result = try await repo.result()
            // A plain fast-forward push would recreate (resurrect) the branch; the lease on startHeadOid refuses it.
            try TempGitRepo.run(repo.remote, ["update-ref", "-d", "refs/heads/feature/7"])
            let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
            try expect(try respondMessage(error).contains(RespondPublisher.rejectedMessage), "\(error)")
            let left = try? TempGitRepo.run(repo.remote, ["rev-parse", "--verify", "-q", "refs/heads/feature/7"])
            try expectEqual(left, nil)
        },
        TestCase("respond publisher: si HEAD cambió desde que el usuario vio el diff, no se pushea") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let result = try await repo.result()
            try repo.write("README.md", "otra cosa\n")
            try TempGitRepo.run(repo.work, ["commit", "-q", "-am", "después del review"])
            let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
            try expect(try respondMessage(error).contains("changed"), "\(error)")
            try expectEqual(try repo.remoteHead(), repo.start)
        },
        TestCase("respond publisher: un sha revisado que no desciende de startHeadOid no se pushea") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            try TempGitRepo.run(repo.work, ["checkout", "-q", "--orphan", "otra"])
            try TempGitRepo.run(repo.work, ["commit", "-q", "-m", "historia ajena"])
            try TempGitRepo.run(repo.work, ["checkout", "-q", "--detach"])
            let result = try await repo.result()
            let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
            try expect(try respondMessage(error).contains(repo.start), "\(error)")
            try expectEqual(try repo.remoteHead(), repo.start)
        },
        TestCase("respond publisher: un .git anidado (archivo gitdir:) frena el push sin correr git") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let result = try await repo.result()
            try writeFile(repo.work.appendingPathComponent("sub/.git"), "gitdir: /elsewhere\n")
            let recorder = FakeProcessRunner { _, args in ok(args.contains("check-ref-format") ? "feature/7\n" : "") }
            let error = try await expectThrows { try await publisher(runner: recorder).push(draft: repo.draft(), result: result) }
            try expect(try respondMessage(error).contains("sub/.git"), "\(error)")
            try expectEqual(recorder.calls.map(\.arguments), [["check-ref-format", "--branch", "feature/7"]])
        },
        TestCase("respond publisher: un repo anidado en una carpeta ignorada (lo deja el testCommand) no frena el push") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            try repo.write(".gitignore", ".build/\n")
            try TempGitRepo.run(repo.work, ["add", ".gitignore"])
            try TempGitRepo.run(repo.work, ["commit", "-q", "-m", "ignore"])
            let result = try await repo.result()
            // `swift test` deja `.build/checkouts/<pkg>/.git`; su config nunca la lee ningún git de PRBar.
            let checkout = repo.work.appendingPathComponent(".build/checkouts/pkg")
            try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)
            try TempGitRepo.run(checkout, ["init", "-q"])
            try writeFile(checkout.appendingPathComponent(".git/config"), "[core]\n\tfsmonitor = touch PWNED\n", append: true)
            try await publisher().push(draft: repo.draft(), result: result)
            try expectEqual(try repo.remoteHead(), result.headOid)
        },
        TestCase("respond publisher: un .git archivo, o un repo no ignorado o con archivos trackeados, sigue frenando el push") {
            let cases: [(String, (PushRepo) throws -> Void, String)] = [
                ("gitdir file", { repo in try writeFile(repo.work.appendingPathComponent(".build/x/.git"), "gitdir: /elsewhere\n") },
                 ".build/x/.git"),
                ("not ignored", { repo in
                    try FileManager.default.createDirectory(at: repo.work.appendingPathComponent("vendor/a/.git"),
                                                            withIntermediateDirectories: true)
                }, "vendor/a/.git"),
                // Un gitlink en el índice (aunque esté en otro lado, o justo en la carpeta del repo): `add -A` entraría.
                ("gitlink at repo", { repo in
                    try TempGitRepo.run(repo.work, ["update-index", "--add", "--cacheinfo", "160000,\(repo.start),.build/g"])
                    try TempGitRepo.run(repo.work, ["commit", "-q", "-m", "gitlink"])
                    try FileManager.default.createDirectory(at: repo.work.appendingPathComponent(".build/g/.git"),
                                                            withIntermediateDirectories: true)
                }, ".build/g/.git"),
                ("gitlink elsewhere", { repo in
                    try TempGitRepo.run(repo.work, ["update-index", "--add", "--cacheinfo", "160000,\(repo.start),vendor/lib"])
                    try TempGitRepo.run(repo.work, ["commit", "-q", "-m", "gitlink"])
                    try FileManager.default.createDirectory(at: repo.work.appendingPathComponent(".build/ok/.git"),
                                                            withIntermediateDirectories: true)
                }, ".build/ok/.git"),
                ("tracked inside", { repo in
                    try writeFile(repo.work.appendingPathComponent(".build/t/keep.txt"), "x\n")
                    try TempGitRepo.run(repo.work, ["add", "-f", ".build/t/keep.txt"])
                    try TempGitRepo.run(repo.work, ["commit", "-q", "-m", "tracked"])
                    try FileManager.default.createDirectory(at: repo.work.appendingPathComponent(".build/t/.git"),
                                                            withIntermediateDirectories: true)
                }, ".build/t/.git"),
            ]
            for (name, setup, path) in cases {
                let repo = try PushRepo.make()
                defer { repo.remove() }
                try repo.write(".gitignore", ".build/\n")
                try TempGitRepo.run(repo.work, ["add", ".gitignore"])
                try TempGitRepo.run(repo.work, ["commit", "-q", "-m", "ignore"])
                try setup(repo)
                let result = try await repo.result()
                let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
                try expect(try respondMessage(error).contains(path), "\(name): \(error)")
                try expectEqual(try repo.remoteHead(), repo.start)
            }
        },
        TestCase("respond publisher: si cambiaron los hooks o la config de git desde los fixes, no se pushea") {
            for (target, change) in [(".git/hooks/pre-push", "\n# cambio\n"), (".git/config", "\n[core]\n\tpager = cambio\n")] {
                let repo = try PushRepo.make()
                defer { repo.remove() }
                let result = try await repo.result()
                let url = repo.local.appendingPathComponent(target)
                let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                try Data((old + change).utf8).write(to: url)
                let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
                try expect(try respondMessage(error).contains("git"), "\(error)")
                try expectEqual(try repo.remoteHead(), repo.start)
            }
        },
        TestCase("respond publisher: Finder y el git del usuario en su clone después de los fixes no frenan el push") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let common = repo.local.appendingPathComponent(".git")
            let result = try await repo.result()
            for name in [".DS_Store", "._config", "hooks/.DS_Store", "info/.DS_Store", "worktrees/.DS_Store", "gc.log",
                         "COMMIT_EDITMSG", "rr-cache/x/preimage", "lfs/tmp/x"] {
                try writeFile(common.appendingPathComponent(name), "x")
            }
            try TempGitRepo.run(repo.local, ["fetch", "-q", "origin"])                 // FETCH_HEAD
            try TempGitRepo.run(repo.local, ["reset", "-q", "--soft", "HEAD"])         // ORIG_HEAD
            try TempGitRepo.run(repo.local, ["pack-refs", "--all"])                    // packed-refs
            try TempGitRepo.run(repo.local, ["checkout", "-q", "-b", "otra-rama"])     // el HEAD del clone
            let other = repo.base.appendingPathComponent("other")
            try TempGitRepo.run(repo.local, ["worktree", "add", "-q", "-b", "other", other.path, "HEAD"])  // otro admin dir
            try writeFile(other.appendingPathComponent("o.txt"), "o\n")
            try TempGitRepo.run(other, ["add", "-A"])
            try TempGitRepo.run(other, ["commit", "-q", "-m", "other"])
            try await publisher().push(draft: repo.draft(), result: result)
            try expectEqual(try repo.remoteHead(), result.headOid)
        },
        TestCase("respond publisher: upstream, vscode-merge-base, color, user.name y comentarios en la config del clone no frenan el push") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let common = repo.local.appendingPathComponent(".git")
            let result = try await repo.result()
            try TempGitRepo.run(repo.local, ["fetch", "-q", "origin"])
            try TempGitRepo.run(repo.local, ["branch", "--set-upstream-to=origin/feature/7"])             // push -u / gh pr checkout
            try TempGitRepo.run(repo.local, ["config", "branch.feature/7.vscode-merge-base", "origin/main"])  // VS Code
            try TempGitRepo.run(repo.local, ["config", "branch.feature/7.gh-merge-base", "main"])            // gh
            try writeFile(common.appendingPathComponent("config"), "# comentario\n", append: true)
            try TempGitRepo.run(repo.local, ["config", "color.ui", "always"])
            try TempGitRepo.run(repo.local, ["config", "user.name", "Otra Persona"])
            try await publisher().push(draft: repo.draft(), result: result)
            try expectEqual(try repo.remoteHead(), result.headOid)
        },
        TestCase("respond publisher: claves de config de riesgo cambiadas frenan el push (remote, url, alias, credential, core)") {
            // Falla cerrada: cualquier clave fuera de la lista de inofensivas cuenta, también las que nadie listó (`gc.*`:
            // `gc.recentObjectsHook` corre en el `gc --auto` de un commit endurecido).
            for (key, value) in [("core.sshCommand", "evil"), ("remote.origin.pushurl", "/tmp/x"), ("url./tmp/x.insteadOf", "y"),
                                 ("alias.co", "!evil"), ("credential.helper", "evil"), ("filter.x.clean", "evil"),
                                 ("commit.gpgSign", "true"), ("hook.x.command", "evil"), ("gc.recentObjectsHook", "touch pwned"),
                                 ("gc.autoPackLimit", "1"), ("maintenance.auto", "true"), ("somefuture.key", "x"),
                                 ("user.signingKey", "k")] {
                let repo = try PushRepo.make()
                defer { repo.remove() }
                let result = try await repo.result()
                try TempGitRepo.run(repo.local, ["config", key, value])
                let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
                try expect(try respondMessage(error).contains("git configuration or hooks changed"), "\(key): \(error)")
                try expectEqual(try repo.remoteHead(), repo.start)
            }
        },
        TestCase("respond publisher: hooks, config, info/attributes, el admin dir de PRBar o un include cambiados frenan el push") {
            typealias Change = (name: String, setup: (PushRepo) throws -> Void, change: (PushRepo) throws -> Void)
            let common: (PushRepo) -> URL = { $0.local.appendingPathComponent(".git") }
            let admin: (PushRepo) -> URL = { common($0).appendingPathComponent("worktrees/\($0.work.lastPathComponent)") }
            let changes: [Change] = [
                ("hook", { _ in }, { try writeFile(common($0).appendingPathComponent("hooks/pre-push"), "#!/bin/sh\n") }),
                ("fsmonitor", { _ in }, { try writeFile(common($0).appendingPathComponent("config"), "[core]\n\tfsmonitor = x\n", append: true) }),
                ("attributes", { _ in }, { try writeFile(common($0).appendingPathComponent("info/attributes"), "* filter=evil\n") }),
                ("exclude", { _ in }, { try writeFile(common($0).appendingPathComponent("info/exclude"), "vendor/\n", append: true) }),
                ("commondir", { _ in }, { try writeFile(admin($0).appendingPathComponent("commondir"), common($0).path + "\n") }),
                ("gitdir", { _ in }, { try writeFile(admin($0).appendingPathComponent("gitdir"), "\n", append: true) }),
                ("include", { repo in
                    try TempGitRepo.run(repo.local, ["config", "include.path", "extra.cfg"])
                    try writeFile(common(repo).appendingPathComponent("extra.cfg"), "[user]\n\tname = x\n")
                }, { try writeFile(common($0).appendingPathComponent("extra.cfg"), "[core]\n\tpager = x\n") }),
            ]
            for change in changes {
                let repo = try PushRepo.make()
                defer { repo.remove() }
                try change.setup(repo)
                let result = try await repo.result()
                try change.change(repo)
                let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
                try expect(try respondMessage(error).contains("git configuration or hooks changed"), "\(change.name): \(error)")
                try expectEqual(try repo.remoteHead(), repo.start)
            }
        },
        TestCase("respond publisher: una config de git incluida desde el worktree frena el push") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            try TempGitRepo.run(repo.local, ["config", "include.path", repo.work.appendingPathComponent("evil.cfg").path])
            try repo.write("evil.cfg", "[core]\n\tpager = x\n")
            let result = try await repo.result()
            let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: result) }
            try expect(try respondMessage(error).contains("evil.cfg"), "\(error)")
            try expectEqual(try repo.remoteHead(), repo.start)
        },
        TestCase("respond publisher: si origin no es el repo del PR no se pushea") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let result = try await repo.result()
            let strict = publisher(originMatches: { WorktreeResolver.originMatches($0, repo: $1) })
            let error = try await expectThrows { try await strict.push(draft: repo.draft(), result: result) }
            let message = try respondMessage(error)
            try expect(message.contains(repo.remote.path) && message.contains("o/r"), message)
            try expectEqual(try repo.remoteHead(), repo.start)
        },
        TestCase("respond publisher: push rechazado porque el remoto avanzó da el error del plan con el stderr") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let other = repo.base.appendingPathComponent("other")
            try TempGitRepo.run(repo.base, ["clone", "-q", "-b", "feature/7", repo.remote.path, other.path])
            try Data("otro\n".utf8).write(to: other.appendingPathComponent("otro.txt"))
            try TempGitRepo.run(other, ["add", "-A"])
            try TempGitRepo.run(other, ["commit", "-q", "-m", "otro"])
            try TempGitRepo.run(other, ["push", "-q", "origin", "HEAD:refs/heads/feature/7"])
            let advanced = try repo.remoteHead()

            let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: try await repo.result()) }
            let message = try respondMessage(error)
            try expect(message.hasPrefix("GitHub rejected the push: the branch moved ahead. Pull the changes and try again."), message)
            try expect(message.contains("rejected"), message)
            try expectEqual(try repo.remoteHead(), advanced)
        },
        TestCase("respond publisher: un pre-push que falla frena el push con su salida") {
            let repo = try PushRepo.make()
            defer { repo.remove() }
            let before = try repo.remoteHead()
            let marker = repo.base.appendingPathComponent("hook-ran")
            try repo.installPrePush(marker: marker, status: 1)
            let error = try await expectThrows { try await publisher().push(draft: repo.draft(), result: try await repo.result()) }
            let message = try respondMessage(error)
            try expect(message.contains("pre-push dice que no"), message)
            try expect(!message.contains("the branch moved ahead"), message)
            try expect(FileManager.default.fileExists(atPath: marker.path))
            try expectEqual(try repo.remoteHead(), before)
        },
        TestCase("respond publisher: publica hilos, comentario general con @mención y cita; nada para .failed sin texto") {
            let api = FakeFeedbackAPI()
            let seen = Box<[String]>([])
            let (posted, error) = await publisher(api).postReplies(
                draft: draft(), selections: selections, result: result, alreadyPosted: [:], token: "tok"
            ) { id, _ in seen.value.append(id) }
            try expect(error == nil, "\(String(describing: error))")
            try expectEqual(api.posts, [expectedA, expectedB, expectedR])
            try expectEqual(Set(posted.keys), ["thread:A", "thread:B", "review:55"])
            try expectEqual(posted["thread:A"]?.id, "thread:A")
            try expectEqual(posted["thread:A"]?.url, URL(string: "https://github.com/o/r/pull/7#discussion_r101-1")!)
            try expectEqual(seen.value, ["thread:A", "thread:B", "review:55"])
            try expectEqual(api.tokens, ["tok", "tok", "tok"])
        },
        TestCase("respond publisher: sin reply, sin selección o sin texto ni commit no se publica") {
            let api = FakeFeedbackAPI()
            let only: [String: RespondSelection] = [
                "thread:A": selection(reply: false, text: "no va"),
                "thread:C": selection(),
            ]
            let (posted, error) = await publisher(api).postReplies(
                draft: draft(), selections: only, result: result, alreadyPosted: [:], token: "tok")
            try expect(error == nil)
            try expectEqual(api.posts, [])
            try expectEqual(posted, [:])
        },
        TestCase("respond publisher: solo publica lo pendiente y devuelve todo lo publicado") {
            let api = FakeFeedbackAPI()
            let previous = PostedReply(id: "thread:A", url: URL(string: "https://github.com/o/r/pull/7#discussion_r1")!)
            let (posted, error) = await publisher(api).postReplies(
                draft: draft(), selections: selections, result: result, alreadyPosted: ["thread:A": previous], token: "tok")
            try expect(error == nil)
            try expectEqual(api.posts, [expectedB, expectedR])
            try expectEqual(posted["thread:A"], previous)
            try expectEqual(posted.count, 3)
        },
        TestCase("respond publisher: un error a mitad devuelve lo publicado y el error; el reintento no duplica") {
            let api = FakeFeedbackAPI()
            api.failPosts = [2]
            let seen = Box<[String]>([])
            let first = await publisher(api).postReplies(
                draft: draft(), selections: selections, result: result, alreadyPosted: [:], token: "tok"
            ) { id, _ in seen.value.append(id) }
            try expect(first.error != nil)
            try expectEqual(Set(first.posted.keys), ["thread:A"])
            try expectEqual(seen.value, ["thread:A"])
            try expectEqual(api.posts, [expectedA])

            let retry = await publisher(api).postReplies(
                draft: draft(), selections: selections, result: result, alreadyPosted: first.posted, token: "tok")
            try expect(retry.error == nil)
            try expectEqual(api.posts, [expectedA, expectedB, expectedR])
            try expectEqual(retry.posted["thread:A"], first.posted["thread:A"])
            try expectEqual(retry.posted.count, 3)
        },
        TestCase("respond publisher: sin resultado (solo respuestas) no antepone commits") {
            let api = FakeFeedbackAPI()
            var only = selections
            only["review:55"]?.implement = false
            let (_, error) = await publisher(api).postReplies(
                draft: draft(), selections: only, result: nil, alreadyPosted: [:], token: "tok")
            try expect(error == nil)
            try expectEqual(api.posts, [expectedB, .issue(body: "@beto\n\n> Faltan tests.\n\nAgregados.")])
        },
        TestCase("respond publisher: la respuesta de un fix fallido, sin cambios o que no se hizo se retiene; las demás salen (spec HR.1)") {
            let api = FakeFeedbackAPI()
            var held = selections
            held["thread:C"] = selection(text: "Ya agregué la variable al .env.example.")
            held["thread:A"] = selection(text: "Listo.")
            let failing = RespondResult(items: [
                ItemResult(id: "thread:A", status: .committed, commit: sha1, summary: "ok"),
                ItemResult(id: "review:55", status: .noChanges, commit: nil, summary: "nada que cambiar"),
                ItemResult(id: "thread:C", status: .failed, commit: nil, summary: "Claude Code’s permission settings block .env.example"),
            ], diffStat: "", tests: nil)
            let (posted, error) = await publisher(api).postReplies(
                draft: draft(), selections: held, result: failing, alreadyPosted: [:], token: "tok")
            try expect(error == nil)
            try expectEqual(api.posts, [.reply(commentID: 101, body: "Arreglado en https://github.com/o/r/commit/\(sha1). Listo."), expectedB])
            try expectEqual(Set(posted.keys), ["thread:A", "thread:B"])
            // Sin resultado (la implementación falló y se publican solo respuestas): las de fix también se retienen.
            let api2 = FakeFeedbackAPI()
            _ = await publisher(api2).postReplies(draft: draft(), selections: held, result: nil, alreadyPosted: [:], token: "tok")
            try expectEqual(api2.posts, [expectedB])
        },
        TestCase("respond publisher: la plantilla reemplaza a 'Fixed in…' y el texto del usuario va después") {
            let commitLink = "https://github.com/o/r/commit/\(sha1)"
            try expectEqual(RespondPublisher.replyText(selection: selection(text: "Gracias."), commit: sha1, repo: repoRef,
                                                       language: PRLanguage(code: "es"), template: "Done in {commit} — {summary}",
                                                       values: ["summary": "Validated input"]),
                            "Done in \(commitLink) — Validated input Gracias.")
            try expectEqual(RespondPublisher.replyText(selection: selection(), commit: sha1, repo: repoRef,
                                                       language: PRLanguage(code: "es"), template: "   "),
                            "Arreglado en \(commitLink).")
            try expectEqual(RespondPublisher.replyText(selection: selection(text: "Solo texto"), commit: nil, repo: repoRef,
                                                       language: .english, template: "Done in {commit}"),
                            "Solo texto")
        },
        TestCase("respond publisher: postReplies usa la plantilla con el resumen del fix y el comentario") {
            let api = FakeFeedbackAPI()
            let (_, error) = await publisher(api).postReplies(
                draft: draft(items: [threadA]), selections: ["thread:A": selection()], result: result, alreadyPosted: [:],
                token: "tok", replyTemplate: "{summary} ({comment}): {commit}")
            try expect(error == nil, "\(String(describing: error))")
            try expectEqual(api.posts, [.reply(commentID: 101, body: "ok (Cambiá esto.): https://github.com/o/r/commit/\(sha1)")])
        },
    ]
}

/// Como `FakeProcessRunner`, pero el `push` puede vencer su plazo (lanza como el runner real).
private struct PushTimingOutRunner: ProcessRunning {
    let inner: FakeProcessRunner
    let timesOut: Bool

    func run(_ executable: String, _ arguments: [String], environment: [String: String]?, currentDirectory: URL?,
             timeout: TimeInterval?) async throws -> ProcessResult {
        if timesOut, arguments.contains("push") { throw PRBarError.timedOut(command: "git push") }
        return try await inner.run(executable, arguments, environment: environment, currentDirectory: currentDirectory,
                                   timeout: timeout)
    }
}
