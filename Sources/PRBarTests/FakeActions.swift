import Foundation
import PRBarCore

/// `AppModel` de mentira: anota qué método se llamó (con los argumentos que importan) y devuelve algo mínimo.
@MainActor
final class FakeActions: StatusActions, ReviewActions, RespondActions, MergeActions, ConfigActions, SlackActions,
    ChatCommandActions, UpdateCommandActions, InstructionCommandActions, ResourceActions, RunnerActions, CIFixUsageActions, ConflictsActions {
    var calls: [String] = [] {
        didSet {
            // Cada llamada con su `CommandOrigin` (vaciar `calls` vacía también los orígenes).
            if calls.count > oldValue.count {
                origins.append(contentsOf: repeatElement(CommandOrigin.current, count: calls.count - oldValue.count))
            } else {
                origins = Array(origins.prefix(calls.count))
            }
        }
    }
    /// Si no es nil, los métodos que pueden fallar la lanzan.
    var failure: Error?
    /// What `sessionList` returns.
    var sessions: [ClaudeSessionInfo] = []
    /// Eventos que mandan los comandos con `wait`.
    var waitEvents: [CommandEvent] = []
    /// Lo que devuelven `reviewShow` y `respondShow` (las preguntas de publicar, pushear y responder lo miran antes).
    var reviewPhase: ReviewPhase?
    var respondPhase: RespondPhase?
    /// El paso que devuelven `reviewShow` y `respondShow` (spec LP.5).
    var reviewActivity: JobActivity?
    /// Lo que devuelven `listPRs` y el motivo de `reviewShow` (spec AR.4).
    var prs: [PRInfo] = []
    var reviewUpdateReason: ReviewUpdateReason?
    var respondActivity: JobActivity?
    /// Lo que `mergePreview` dice que impide mergear (`MergePreviewInfo.problem`).
    var previewProblem: String?
    /// Si no es nil, merge, publicar el review y las llamadas a Slack tardan esto (cancelable, como `URLSession`).
    var networkDelay: Duration?

    private func network() async throws {
        if let networkDelay { try await Task.sleep(for: networkDelay) }
    }

    /// What `mailboxShow`/`mailboxSetURL` and `mailboxList` return.
    var mailboxInfo = MailboxInfo(serverURL: "https://buzon.example.com", hasToken: true, configured: true,
                                  connection: .connected, user: "fede", waiting: 2, lastRefresh: t0)
    var mailboxCharlas = FakeMailbox.charlas

    func mailboxNetwork() async throws { try await network() }

    private let link = PRLink(pr: "acme/api#1", url: URL(string: "https://github.com/acme/api/pull/1")!)

    /// `CommandOrigin.current` de cada entrada de `calls` (el puente del iPhone lo pone alrededor del comando).
    private(set) var origins: [CommandOrigin] = []

    /// Los orígenes de las llamadas cuyo nombre empieza con alguno de `prefixes` (el feed también llama a la app).
    func origins(of prefixes: [String]) -> [CommandOrigin] {
        zip(calls, origins).filter { call, _ in prefixes.contains { call.hasPrefix($0 + " ") } }.map(\.1)
    }

    private func record(_ call: String) throws {
        calls.append(call)
        if let failure { throw failure }
    }

    private func emit(_ events: CommandEventSink) { waitEvents.forEach(events) }

    // MARK: StatusActions
    /// Lo que devuelve `status()` (el feed del iPhone mira si cambió).
    var statusVersion = "test"
    var badge = 0
    func status() async throws -> StatusInfo {
        try record("status"); return StatusInfo(appVersion: statusVersion, badgeCount: badge)
    }
    func listPRs(list: PRListFilter?, account: String?, tab: PopoverTab?) throws -> [PRInfo] {
        try record("listPRs \(list?.rawValue ?? "-") \(account ?? "-") \(tab?.rawValue ?? "-")"); return prs
    }
    func resolvePR(_ pr: String) throws -> PRLink { try record("resolvePR \(pr)"); return link }
    func historyList(repo: String?, kind: HistoryKind?, limit: Int?, search: String?) -> [HistoryEntryInfo] {
        calls.append("historyList"); return []
    }
    func historyShow(id: String) throws -> HistoryDetail {
        try record("historyShow \(id)")
        return HistoryDetail(entry: HistoryEntryInfo(id: UUID(), kind: .review, pr: "acme/api#1", repo: "acme/api", number: 1,
                                                     title: "T", status: "ready", startedAt: t0), prURL: link.url)
    }
    func historyReopen(id: String) throws { try record("historyReopen \(id)") }
    func refresh() async { calls.append("refresh") }
    func open(pr: String, target: OpenTarget) throws -> PRLink { try record("open \(pr) \(target.rawValue)"); return link }
    func openSettings(tab: SettingsTabName?) { calls.append("openSettings \(tab?.rawValue ?? "-")") }
    func openHistory(id: String?) throws { try record("openHistory \(id ?? "-")") }
    func quit() { calls.append("quit") }
    /// Lo que responde `openPopover` después de esperar (la app mira si el popover quedó en pantalla).
    var popoverShown = true
    func openPopover(tab: PopoverTab?) async -> PopoverInfo {
        calls.append("openPopover \(tab?.rawValue ?? "-")")
        await Task.yield()
        return PopoverInfo(tab: tab ?? .toReview, shown: popoverShown)
    }

    // MARK: ReviewActions
    func reviewStart(pr: String, wait: Bool, events: CommandEventSink) async throws -> ReviewInfo {
        try record("reviewStart \(pr) wait=\(wait)"); if wait { emit(events) }; return ReviewInfo(prID: pr, phase: nil)
    }
    func reviewShow(pr: String) throws -> ReviewInfo {
        try record("reviewShow \(pr)")
        var info = ReviewInfo(prID: pr, phase: reviewPhase)
        info.activity = reviewActivity
        info.updateReason = reviewUpdateReason
        return info
    }
    func reviewEdit(pr: String, finding: String, title: String?, body: String?) throws -> ReviewInfo {
        try record("reviewEdit \(pr) \(finding) title=\(title ?? "-") body=\(body ?? "-")"); return ReviewInfo(prID: pr, phase: nil)
    }
    func reviewSetIncluded(pr: String, findings: [String], all: Bool, included: Bool) throws -> ReviewInfo {
        try record("reviewSetIncluded \(pr) \(findings) all=\(all) included=\(included)"); return ReviewInfo(prID: pr, phase: nil)
    }
    func reviewSetComment(pr: String, text: String) throws -> ReviewInfo {
        try record("reviewSetComment \(pr) \(text)"); return ReviewInfo(prID: pr, phase: nil)
    }
    func reviewPublish(pr: String, event: ReviewEvent, only: [String]?, withComments: Bool, allInBody: Bool) async throws -> PublishedReviewInfo {
        try await network()
        try record("reviewPublish \(pr) \(event.rawValue) only=\(only ?? []) comments=\(withComments) body=\(allInBody)")
        return PublishedReviewInfo(pr: pr, url: link.url, action: "approve", comments: 0, publishedAt: t0)
    }
    func reviewCancel(pr: String) throws { try record("reviewCancel \(pr)") }
    func reviewDismiss(pr: String) throws { try record("reviewDismiss \(pr)") }

    // MARK: RespondActions
    /// Lo que devuelven los comandos de Respond en vez del vacío (spec HR.2: respuestas retenidas).
    var respondInfoOverride: RespondInfo?
    private func respondInfo(_ pr: String) -> RespondInfo {
        if let respondInfoOverride { return respondInfoOverride }
        var info = RespondInfo(prID: pr, phase: respondPhase, record: nil, selections: [:], runningTests: false, testCommand: nil)
        info.activity = respondActivity
        return info
    }
    func respondStart(pr: String, wait: Bool, events: CommandEventSink) async throws -> RespondInfo {
        try record("respondStart \(pr) wait=\(wait)"); if wait { emit(events) }; return respondInfo(pr)
    }
    func respondShow(pr: String) throws -> RespondInfo { try record("respondShow \(pr)"); return respondInfo(pr) }
    func respondSelect(pr: String, items: [String], change: RespondSelectionChange) throws -> RespondInfo {
        try record("respondSelect \(pr) \(items) implement=\(change.implement.map(String.init) ?? "-") reply=\(change.reply.map(String.init) ?? "-") text=\(change.replyText ?? "-") plan=\(change.fixPlan ?? "-")")
        return respondInfo(pr)
    }
    func respondReset(pr: String) throws -> RespondInfo { try record("respondReset \(pr)"); return respondInfo(pr) }
    func respondImplement(pr: String, wait: Bool, events: CommandEventSink) async throws -> RespondInfo {
        try record("respondImplement \(pr) wait=\(wait)"); return respondInfo(pr)
    }
    func respondTest(pr: String, wait: Bool, events: CommandEventSink) async throws -> RespondInfo {
        try record("respondTest \(pr) wait=\(wait)"); return respondInfo(pr)
    }
    func respondDiff(pr: String) throws -> RespondDiff {
        try record("respondDiff \(pr)"); return RespondDiff(pr: pr, diffStat: "", diff: nil, truncated: false, sensitiveChanges: [])
    }
    func respondPush(pr: String, wait: Bool, mode: RespondMode?, events: CommandEventSink) async throws -> RespondInfo {
        try record("respondPush \(pr) wait=\(wait)\(mode.map { " mode=\($0.rawValue)" } ?? "")"); return respondInfo(pr)
    }
    func respondPushAnyway(pr: String, wait: Bool, mode: RespondMode?, events: CommandEventSink) async throws -> RespondInfo {
        try record("respondPushAnyway \(pr) wait=\(wait)\(mode.map { " mode=\($0.rawValue)" } ?? "")"); return respondInfo(pr)
    }
    func respondPostReply(pr: String, item: String, text: String?) async throws -> RespondInfo {
        try record("respondPostReply \(pr) \(item) text=\(text ?? "-")"); return respondInfo(pr)
    }
    func respondReplyOnly(pr: String, wait: Bool, events: CommandEventSink) async throws -> RespondInfo {
        try record("respondReplyOnly \(pr) wait=\(wait)"); return respondInfo(pr)
    }
    func respondCancel(pr: String) throws { try record("respondCancel \(pr)") }
    func respondDismiss(pr: String) throws { try record("respondDismiss \(pr)") }

    // MARK: MergeActions
    func merge(pr: String, method: MergeMethod?, expectedHeadOid: String) async throws -> MergeInfo {
        try await network()
        try record("merge \(pr) \(method?.rawValue ?? "default") head=\(expectedHeadOid)")
        return MergeInfo(pr: pr, method: method ?? .squash, mergedAt: t0, url: link.url)
    }
    func mergeDismiss(pr: String) throws { try record("mergeDismiss \(pr)") }
    func mergePreview(pr: String, method: MergeMethod?) async throws -> MergePreviewInfo {
        try record("mergePreview \(pr) \(method?.rawValue ?? "default")")
        let state = PRMergeState(nodeID: "PR_1", mergeable: .mergeable, status: .unstable, commitCount: 3)
        let item = ClassifiedPR(pr: makePR(repo: RepoRef(owner: "acme", name: "api"), number: 1, author: "me",
                                           head: "c0ffee1234", merge: state), category: .readyToMerge, account: "me")
        let options = MergeOptions(availability: .enabled(note: "Some checks are failing"), methods: [.squash, .merge],
                                   defaultMethod: .squash)
        return MergePreviewInfo(item: item, method: method ?? .squash, options: options, deletesBranch: true, phase: nil,
                                problem: previewProblem)
    }

    // MARK: ConfigActions
    private let repoInfo = RepoInfo(config: RepoConfig(owner: "acme", name: "api"), account: "me")
    func configShow() -> AppConfig { calls.append("configShow"); return AppConfig() }
    func configSetRefreshInterval(minutes: Int) throws { try record("configSetRefreshInterval \(minutes)") }
    func configSetLaunchAtLogin(enabled: Bool) throws { try record("configSetLaunchAtLogin \(enabled)") }
    func configSetAlwaysShowInDock(enabled: Bool) throws { try record("configSetAlwaysShowInDock \(enabled)") }
    func accountList() -> [AccountInfo] { calls.append("accountList"); return [] }
    func accountSetEnabled(login: String, enabled: Bool) throws { try record("accountSetEnabled \(login) \(enabled)") }
    func accountReload() async throws -> [AccountInfo] { try record("accountReload"); return [] }
    func repoList(account: String?) throws -> [RepoInfo] { try record("repoList \(account ?? "-")"); return [] }
    func repoAvailable(account: String?, reload: Bool) async throws -> [String] { try record("repoAvailable reload=\(reload)"); return [] }
    func repoAdd(repo: String, account: String?) async throws -> RepoInfo { try record("repoAdd \(repo)"); return repoInfo }
    func repoRemove(repo: String, account: String?) throws { try record("repoRemove \(repo)") }
    func repoSet(repo: String, account: String?, changes: RepoChanges) async throws -> RepoInfo {
        try record("repoSet \(repo) path=\(changes.localPath?.value ?? "-") add=\(changes.addBranches)"); return repoInfo
    }
    func repoBranches(repo: String, account: String?, reload: Bool) async throws -> BranchesInfo {
        try record("repoBranches \(repo)"); return BranchesInfo(repo: repo, defaultBranch: "main", branches: [], selected: [])
    }
    func followList(repo: String?, account: String?) throws -> [FollowInfo] { try record("followList"); return [] }
    func followAdd(repo: String, users: [String], account: String?) async throws -> FollowInfo {
        try record("followAdd \(repo) \(users)"); return FollowInfo(repo: repo, account: "me", users: users)
    }
    func followRemove(repo: String, users: [String], account: String?) throws -> FollowInfo {
        try record("followRemove \(repo) \(users)"); return FollowInfo(repo: repo, account: "me", users: [])
    }
    func followSuggestions(repo: String, account: String?) async throws -> [UserSuggestionInfo] {
        try record("followSuggestions \(repo)"); return []
    }
    func notifyList() async -> NotificationsInfo {
        calls.append("notifyList"); return NotificationsInfo(settings: NotificationSettings(), deniedInMacOS: false)
    }
    func notifySet(kind: NotificationSettingName, enabled: Bool) throws { try record("notifySet \(kind.rawValue) \(enabled)") }
    func notifySetEnabled(enabled: Bool) throws { try record("notifySetEnabled \(enabled)") }
    func claudeShow() -> ClaudeSettings { calls.append("claudeShow"); return ClaudeSettings() }
    func claudeSet(changes: ClaudeChanges) throws -> ClaudeSettings {
        try record("claudeSet filter=\(changes.filterEnabled.map(String.init) ?? "-")"); return ClaudeSettings()
    }
    func claudeReset() throws -> ClaudeSettings { try record("claudeReset"); return ClaudeSettings() }
    func claudeSkillList() async -> [SkillInfo] { calls.append("claudeSkillList"); return [] }
    func toolsList() -> [ToolInfo] { calls.append("toolsList"); return [] }
    func toolsSet(tool: ToolName, path: String?) async throws -> [ToolInfo] {
        try record("toolsSet \(tool.rawValue) \(path ?? "auto")"); return []
    }

    // MARK: SlackActions
    private let check = SlackCheckInfo(user: "me", team: "Acme", provider: .userToken)
    func slackShow() -> SlackInfo {
        calls.append("slackShow")
        return SlackInfo(settings: SlackSettings(), connected: false, hasToken: false, needsUserToken: false, issues: [])
    }
    func slackSetEnabled(enabled: Bool) throws { try record("slackSetEnabled \(enabled)") }
    func slackSetProvider(provider: SlackProvider) throws { try record("slackSetProvider \(provider.rawValue)") }
    func slackTokenSet(token: String) async throws -> SlackCheckInfo { try await network(); try record("slackTokenSet \(token.count)"); return check }
    func slackTokenClear() throws { try record("slackTokenClear") }
    func slackSetToggle(toggle: SlackToggleName, enabled: Bool) throws { try record("slackSetToggle \(toggle.rawValue) \(enabled)") }
    func slackSetEmoji(kind: SlackEmojiKind, name: String) throws { try record("slackSetEmoji \(kind.rawValue) \(name)") }
    func slackSetSearchDays(days: Int) throws { try record("slackSetSearchDays \(days)") }
    func slackTemplateList() -> [TemplateInfo] { calls.append("slackTemplateList"); return [] }
    func slackTemplateSet(template: SlackTemplateName, text: String) throws { try record("slackTemplateSet \(template.rawValue)") }
    func slackTemplateReset(template: SlackTemplateName) throws { try record("slackTemplateReset \(template.rawValue)") }
    func slackCheck() async throws -> SlackCheckInfo { try record("slackCheck"); return check }
    func slackSelfTest() async throws -> [SelfTestStepInfo] { try await network(); try record("slackSelfTest"); return [] }
    func slackChannels(reload: Bool) async throws -> [ChannelInfo] { try record("slackChannels reload=\(reload)"); return [] }

    // MARK: ChatCommandActions
    private func chatInfo(_ pr: String, kind: String = "review") -> ChatInfo {
        ChatInfo(pr: pr, kind: kind, readOnly: false, running: false, lockReason: nil, messages: [])
    }
    func chatSend(pr: String, message: String, events: CommandEventSink) async throws -> ChatInfo {
        try record("chatSend \(pr) \(message)"); emit(events); return chatInfo(pr)
    }
    func chatShow(pr: String) throws -> ChatInfo { try record("chatShow \(pr)"); return chatInfo(pr) }
    func chatUndo(pr: String, confirmed: Bool) async throws -> ChatInfo { try record("chatUndo \(pr) \(confirmed)"); return chatInfo(pr) }
    func chatStop(pr: String) throws -> ChatInfo { try record("chatStop \(pr)"); return chatInfo(pr) }

    // MARK: UpdateCommandActions
    /// Lo que encuentra `updateCheck` (`nil` = al día).
    var updateLatest: String?
    func updateCheck() async throws -> UpdateInfo {
        try record("updateCheck"); return UpdateInfo(installed: "1.0.0", latest: updateLatest)
    }
    /// `updateInstall` manda `waitEvents` y se queda esperando (hasta que la conexión se corte), como la app que se
    /// reinicia.
    var updateInstallHangs = false
    func updateInstall(cancelJobs: Bool, events: @escaping CommandEventSink) async throws -> UpdateInfo {
        try record("updateInstall \(cancelJobs)")
        if updateInstallHangs {
            emit(events)
            try await Task.sleep(for: .seconds(30))
        }
        return UpdateInfo(installed: "1.0.0")
    }
    func updateCancel() throws { try record("updateCancel") }
    func updateSkip(version: String?) async throws -> UpdateInfo {
        try record("updateSkip \(version ?? "-")"); return UpdateInfo(installed: "1.0.0", skipped: true)
    }
    func configSetUpdateInterval(hours: Int) throws { try record("configSetUpdateInterval \(hours)") }

    // MARK: InstructionCommandActions
    private let rule = RuleInfo(id: "r1", scope: "global", appliesTo: [.review], text: "x", source: "manual", enabled: true,
                                updatedAt: t0)
    func rulesList(repo: String?) throws -> [RuleInfo] { try record("rulesList \(repo ?? "-")"); return [rule] }
    func rulesAdd(text: String, scope: RuleScope, appliesTo: [RuleStage]) throws -> RuleInfo {
        try record("rulesAdd \(RuleInfo.scopeName(scope)) \(appliesTo.map(\.rawValue)) \(text)"); return rule
    }
    func rulesEdit(id: String, text: String?, scope: RuleScope?, appliesTo: [RuleStage]?) throws -> RuleInfo {
        try record("rulesEdit \(id)"); return rule
    }
    func rulesRemove(id: String) throws { try record("rulesRemove \(id)") }
    func rulesSetEnabled(id: String, enabled: Bool) throws { try record("rulesSetEnabled \(id) \(enabled)") }
    func rulesChatSend(message: String, events: CommandEventSink) async throws -> ChatInfo {
        try record("rulesChatSend \(message)"); emit(events); return chatInfo("", kind: "instructions")
    }
    func rulesChatShow() -> ChatInfo { calls.append("rulesChatShow"); return chatInfo("", kind: "instructions") }
    func rulesChatUndo(confirmed: Bool) async throws -> ChatInfo {
        try record("rulesChatUndo \(confirmed)"); return chatInfo("", kind: "instructions")
    }
    func rulesChatStop() throws -> ChatInfo { try record("rulesChatStop"); return chatInfo("", kind: "instructions") }
    func rulesSuggestions() -> [RuleSuggestionInfo] { calls.append("rulesSuggestions"); return [] }
    func rulesSuggestionAct(id: String, action: SuggestionAction, text: String?) throws -> [RuleInfo] {
        try record("rulesSuggestionAct \(id) \(action.rawValue)"); return [rule]
    }
    func chatProposal(pr: String, number: Int, save: Bool, text: String?, scope: RuleScope?, appliesTo: [RuleStage]?) throws -> ChatInfo {
        try record("chatProposal \(pr) \(number) save=\(save)"); return chatInfo(pr)
    }
    func claudeReviewSet(changes: ReviewOptionChanges) throws -> ClaudeSettings { try record("claudeReviewSet"); return ClaudeSettings() }
    func claudeRespondSet(changes: RespondOptionChanges) throws -> ClaudeSettings { try record("claudeRespondSet"); return ClaudeSettings() }
    func claudeStageSet(stage: PromptStage, change: StageChange) throws -> ClaudeSettings {
        try record("claudeStageSet \(stage.rawValue)"); return ClaudeSettings()
    }
    func claudePromptShow(stage: PromptStage) -> PromptInfo {
        calls.append("claudePromptShow \(stage.rawValue)")
        return PromptInfo(stage: stage, text: "", isDefault: true, requiredVariables: [])
    }
    func claudePromptSet(stage: PromptStage, text: String) throws -> PromptInfo {
        try record("claudePromptSet \(stage.rawValue)"); return PromptInfo(stage: stage, text: text, isDefault: false, requiredVariables: [])
    }
    func claudePromptReset(stage: PromptStage) throws -> PromptInfo {
        try record("claudePromptReset \(stage.rawValue)"); return PromptInfo(stage: stage, text: "", isDefault: true, requiredVariables: [])
    }

    // MARK: ResourceActions
    /// Si no es nil, `resources()` tarda esto (como el muestreo real cuando está viejo).
    var resourcesDelay: Duration?
    func resources() async -> ResourcesInfo {
        calls.append("resources")
        if let resourcesDelay { try? await Task.sleep(for: resourcesDelay) }
        return ResourcesInfo(usage: ResourceUsage(cpuPercent: 0, memoryBytes: 0, processes: [], sampledAt: t0),
                             disk: DiskUsage(items: [], scannedAt: t0))
    }
    var cleanupPlan = CleanupPlan(candidates: [])
    func cleanupPreview(olderThanDays: Int?) async -> CleanupPlan { calls.append("cleanupPreview \(olderThanDays ?? 0)"); return cleanupPlan }
    func cleanup(olderThanDays: Int?, confirmed: Bool, paths: [String]?) async throws -> CleanupResult {
        try record("cleanup \(olderThanDays ?? 0) confirmed=\(confirmed)" + (paths.map { " paths=" + $0.joined(separator: ",") } ?? "")); return CleanupResult()
    }
    func configSetDiskWarning(gigabytes: Int?) throws { try record("setDiskWarning \(gigabytes ?? 0)") }
    func configSetTerminal(_ terminal: TerminalChoice) throws { try record("setTerminal \(terminal.rawValue)") }
    func configSetTerminalCommand(_ command: String) throws { try record("setTerminalCommand \(command)") }
    func configSetKeepSessionFolders(enabled: Bool) throws { try record("setKeepSessionFolders \(enabled)") }

    // MARK: RunnerActions
    /// Los problemas de la verificación que devuelven `runnersList` y `runnerTest`.
    var runnerProblems: [String] = []
    private func runnerInfo(_ name: String, host: String = "devbox", dir: String? = nil, fallback: Bool = true) -> RunnerInfo {
        let check = RunnerHostInfo(host: name, os: "Linux", arch: "x86_64", gitVersion: "git version 2.43.0", claudeVersion: "2.1.318 (Claude Code)",
                                   root: "/home/fede/.prbar/installs/x", problems: runnerProblems, checkedAt: Date(), claudeLoggedIn: runnerProblems.isEmpty)
        return RunnerInfo(destination: RunnerDestination(name: name, endpoint: SSHEndpoint(host: host),
                                                         remoteDir: dir ?? RunnerDestination.defaultRemoteDir, fallbackToLocal: fallback),
                          isDefault: true, lastCheck: check)
    }
    func runnersList() async -> [RunnerInfo] { calls.append("runnersList"); return [runnerInfo("devbox")] }
    func runnerAdd(host: String, name: String?, dir: String?, fallback: Bool) async throws -> RunnerInfo {
        try record("runnerAdd \(host) \(name ?? "-") \(dir ?? "-") fallback=\(fallback)"); return runnerInfo(name ?? host, dir: dir, fallback: fallback)
    }
    func runnerSet(name: String, dir: String?, fallback: Bool?) async throws -> RunnerInfo {
        try record("runnerSet \(name) \(dir ?? "-") \(fallback.map(String.init) ?? "-")"); return runnerInfo(name, dir: dir, fallback: fallback ?? true)
    }
    func runnerRemove(name: String) async throws { try record("runnerRemove \(name)") }
    func runnerTest(name: String) async throws -> RunnerInfo { try record("runnerTest \(name)"); return runnerInfo(name) }
    func runnerDefault(target: String) throws { try record("runnerDefault \(target)") }

    // MARK: CIFixUsageActions
    func ciList() throws -> [CIListEntry] {
        try record("ciList")
        return [CIListEntry(pr: "acme/api#12", title: "Add rate limiting", url: URL(string: "https://github.com/acme/api/pull/12")!,
                            account: "fede", phase: nil, respondInProgress: false, unavailableReason: nil)]
    }
    func ciFix(pr: String, wait: Bool, events: CommandEventSink) async throws -> RespondInfo {
        try record("ciFix \(pr) wait=\(wait)")
        if wait { waitEvents.forEach(events) }
        var info = respondInfo(pr)
        info.mode = .ciFix
        return info
    }

    // MARK: ConflictsActions
    func conflictsList() throws -> [ConflictsListEntry] {
        try record("conflictsList")
        return [ConflictsListEntry(pr: "acme/api#12", title: "Add rate limiting", url: URL(string: "https://github.com/acme/api/pull/12")!,
                                   account: "fede", baseRef: "main", phase: nil, otherRun: nil, unavailableReason: nil)]
    }
    func conflictsResolve(pr: String, wait: Bool, events: CommandEventSink) async throws -> RespondInfo {
        try record("conflictsResolve \(pr) wait=\(wait)")
        if wait { waitEvents.forEach(events) }
        var info = respondInfo(pr)
        info.mode = .conflicts
        return info
    }

    func usage(month: String?) throws -> UsageInfo {
        try record("usage \(month ?? "-")")
        let usage = ClaudeUsage.run(duration: 192, tokens: ClaudeTokenUsage(inputTokens: 90_000, outputTokens: 2_100), cost: 0.42)
        return UsageInfo(month: UsageMonth(month: month ?? "2026-11", usage: usage, byKind: ["review": usage]),
                         tasks: [UsageTask(id: UUID(), activity: .review("acme/api#7"), stages: ["review", "filter"],
                                           startedAt: t0, finishedAt: t0, usage: usage)])
    }
}

// MARK: RemoteActions
extension FakeActions: RemoteActions {
    private var remoteInfo: RemoteStatusInfo {
        RemoteStatusInfo(enabled: true, relayHost: "relay.example.com", state: "connected", devices: 1, devicesOnline: 1,
                         keepAwake: false, keepingAwake: false, mailbox: true, accountPrefix: "abcd")
    }
    private var remoteDevice: RemoteDeviceInfo {
        RemoteDeviceInfo(id: "dev1abcdefgh", name: "Federico’s iPhone", model: "iPhone 17 Pro", pairedAt: t0, lastSeen: nil,
                         online: true, requirePresence: true, notifications: true)
    }
    private var pairingInfo: RemotePairingInfo {
        RemotePairingInfo(pairing: "p1", qr: "https://prbar.example.com/#pair?v=1", expiresAt: t0.addingTimeInterval(300))
    }

    func remoteStatus() -> RemoteStatusInfo { calls.append("remoteStatus"); return remoteInfo }
    func remoteEnable(relay: String, enrollToken: String) async throws -> RemoteStatusInfo {
        try record("remoteEnable \(relay)")
        try await network()
        return remoteInfo
    }
    func remoteDisable() async throws -> RemoteStatusInfo { try record("remoteDisable"); return remoteInfo }
    func remotePairStart() async throws -> RemotePairingInfo { try record("remotePairStart"); return pairingInfo }
    func remotePairWait(pairing: String, events: CommandEventSink) async throws -> RemotePairingInfo {
        try record("remotePairWait \(pairing)")
        waitEvents.forEach(events)
        var info = pairingInfo
        info.code = "123 456"
        info.deviceName = "Federico’s iPhone"
        info.model = "iPhone 17 Pro"
        return info
    }
    func remotePairConfirm(pairing: String, accepted: Bool) async throws -> RemotePairResult {
        try record("remotePairConfirm \(pairing) \(accepted)")
        return RemotePairResult(device: accepted ? remoteDevice : nil)
    }
    func remoteDevices() -> [RemoteDeviceInfo] { calls.append("remoteDevices"); return [remoteDevice] }
    func remoteRevoke(device: String) async throws -> RemoteDeviceInfo { try record("remoteRevoke \(device)"); return remoteDevice }
    func remoteSetKeepAwake(enabled: Bool) throws -> RemoteStatusInfo { try record("remoteSetKeepAwake \(enabled)"); return remoteInfo }
    func remoteReset() async throws -> RemoteStatusInfo { try record("remoteReset"); return remoteInfo }
    func remoteSetPresenceRequirement(device: String, enabled: Bool) async throws -> RemoteDeviceInfo {
        try record("remoteSetPresenceRequirement \(device) \(enabled)")
        var info = remoteDevice
        info.requirePresence = enabled
        return info
    }
    func remoteSetMailbox(enabled: Bool) async throws -> RemoteStatusInfo { try record("remoteSetMailbox \(enabled)"); return remoteInfo }
}

extension FakeActions: SessionActions {
    func sessionList(pr: String) throws -> [ClaudeSessionInfo] {
        try record("sessionList \(pr)")
        return sessions
    }

    func sessionOpen(pr: String, job: SessionJob?, run: Int?) async throws -> ClaudeSessionInfo {
        try record("sessionOpen \(pr) \(job?.rawValue ?? "-") \(run.map(String.init) ?? "-")")
        return ClaudeSessionInfo(number: 1, label: "Review · stage 1", kind: "review", machine: "this Mac", directory: "/wt/7",
                                 startedAt: t0, sessionID: "0d5b2f4e-8c1a-4e3b-9f6d-2a7c1b3e4f50", busy: false)
    }
}

/// What the Buzón's fake returns (`prbar mailbox`).
enum FakeMailbox {
    static let charlas = [
        CharlaInfo(id: "c-abc123", title: "Caché de sesiones", author: "fede", participants: ["fede", "ale"], others: ["ale"],
                   status: "your_turn", chip: .reply, unread: true, waitingOnMe: true,
                   lastTurn: CharlaTurnInfo(author: "ale", kind: "reply", auto: false, preview: "Ok con la TTL", createdAt: t0),
                   updatedAt: t0),
        CharlaInfo(id: "c-def456", title: "Migración de tokens", author: "ale", participants: ["ale", "fede", "mati"],
                   others: ["ale", "mati"], status: "waiting", chip: .auto, myAuto: true, autoTurn: 2, autoMaxTurns: 10,
                   running: true, updatedAt: t0),
        CharlaInfo(id: "c-ghi789", title: "Nombres de ramas", author: "mati", participants: ["mati", "fede"], others: ["mati"],
                   status: "paused", chip: .paused, pausedReason: "limit", waitingOnMe: true, updatedAt: t0),
    ]
}

extension FakeActions: MailboxActions {
    func mailboxShow() -> MailboxInfo { calls.append("mailboxShow"); return mailboxInfo }
    func mailboxSetURL(url: String) throws -> MailboxInfo { try record("mailboxSetURL \(url)"); return mailboxInfo }
    func mailboxTokenSet(token: String) async throws -> MailboxCheckInfo {
        // Never the token itself in `calls`.
        try record("mailboxTokenSet \(token.count)")
        try await mailboxNetwork()
        return MailboxCheckInfo(user: "fede", serverURL: "https://buzon.example.com")
    }
    func mailboxCheck() async throws -> MailboxCheckInfo {
        try record("mailboxCheck")
        return MailboxCheckInfo(user: "fede", serverURL: "https://buzon.example.com")
    }
    func mailboxClear() throws { try record("mailboxClear") }
    func mailboxList(filter: MailboxListFilter?) async throws -> [CharlaInfo] {
        try record("mailboxList \(filter?.rawValue ?? "-")")
        return mailboxCharlas
    }
    func mailboxOpen(id: String) async throws -> MailboxOpenInfo {
        try record("mailboxOpen \(id)")
        return MailboxOpenInfo(charla: FakeMailbox.charlas[0], shown: popoverShown)
    }
    func mailboxAuto(id: String, enabled: Bool, maxTurns: Int?, pauses: [MailboxPauseName]?) async throws -> CharlaAutoInfo {
        try record("mailboxAuto \(id) \(enabled) max=\(maxTurns.map(String.init) ?? "-") pauses=\(pauses.map { $0.map(\.rawValue).joined(separator: ",") } ?? "-")")
        return CharlaAutoInfo(id: id, title: "Caché de sesiones", enabled: enabled, maxTurns: maxTurns ?? 10,
                              pauses: pauses ?? MailboxPauseName.allCases, contextFolder: nil)
    }
    func mailboxResume(id: String) async throws -> CharlaInfo {
        try record("mailboxResume \(id)")
        return FakeMailbox.charlas[0]
    }
    func mailboxFolder(id: String, path: String?) async throws -> MailboxFolderInfo {
        try record("mailboxFolder \(id) \(path ?? "-")")
        return MailboxFolderInfo(id: id, contextFolder: path)
    }
}
