import PRBarCore
import SwiftUI

/// One charla (spec PRBar "UI" 3): the proposal, the turns in order, "respondiendo…" while my Claude runs, the auto
/// bar, "Pedir borrador" when it's my turn without auto, and the field to ask my Claude for a draft. The draft opens
/// over it (`DraftSheet`).
struct CharlaView: View {
    @ObservedObject var mailbox: MailboxStore
    @ObservedObject var nav: MailboxNavigation
    let charlaID: String
    let maxHeight: CGFloat
    /// Snapshot mode shows the proposal expanded.
    static var initiallyExpanded = false
    @State private var proposalExpanded = CharlaView.initiallyExpanded
    @State private var instruction = ""
    @State private var busy = false
    @State private var actionError: String?

    private var detail: CharlaDetail? { mailbox.details[charlaID] }
    private var summary: CharlaSummary? { mailbox.charlas.first { $0.id == charlaID } ?? detail?.summary }
    private var me: String? { mailbox.me }
    private var running: Bool { mailbox.isRunning(charlaID) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            if let summary, summary.isOpen, detail != nil {
                bottomBars(summary)
            }
        }
        .overlay {
            if let draft = mailbox.drafts[charlaID], let detail, let me {
                DraftSheet(mailbox: mailbox, detail: detail, me: me, draft: draft, maxHeight: maxHeight)
                    .id(draft)
            }
        }
        .task(id: charlaID) { await mailbox.loadDetail(charlaID) }
    }

    // MARK: Header

    private var header: some View {
        MailboxScreenHeader(backHelp: "Volver a las charlas", title: summary?.title ?? "Charla", subtitle: subtitle,
                            back: nav.back) {
            if summary?.isOpen == true {
                Button {
                    nav.open(.auto(charlaID))
                } label: {
                    Label("Auto", systemImage: "bolt.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.violet)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.button).fill(Theme.tint(Theme.violet)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Ajustes de auto-respuesta")
                .accessibilityLabel("Ajustes de auto-respuesta")
            }
        }
    }

    private var subtitle: String? {
        guard let summary else { return nil }
        let others = MailboxNames.list(MailboxNames.others(summary, me: me))
        let people = others.isEmpty ? "Solo vos" : "Vos y \(others)"
        return summary.isOpen ? people : "\(people) · cerrada"
    }

    // MARK: Turns

    @ViewBuilder
    private var content: some View {
        if let detail {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let proposal = detail.proposal {
                            ProposalCard(proposal: proposal, author: detail.summary.author, me: me, expanded: $proposalExpanded)
                        }
                        ForEach(detail.turnos.filter { $0.kind != .proposal }) { turno in
                            TurnoRow(turno: turno, me: me, questions: detail.proposal?.openQuestions ?? [])
                        }
                        if running {
                            HStack(alignment: .center, spacing: 8) {
                                AvatarView(login: me ?? "?", url: nil, size: 22)
                                MailboxTypingLine(text: "Tu Claude está respondiendo…")
                            }
                        }
                        if let closing = detail.closingSummary, !closing.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                MailboxSectionTitle(text: "Cierre")
                                Text(verbatim: closing).font(.system(size: 12)).textSelection(.enabled)
                            }
                            .mailboxCard()
                        }
                        if let note = mailbox.runNotes[charlaID] {
                            MailboxNotice(text: note)
                        }
                        if let actionError {
                            MailboxNotice(text: actionError, isError: true)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(10)
                }
                .frame(maxHeight: maxHeight)
                .fixedSize(horizontal: false, vertical: true)
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: detail.turnos.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        } else if let error = mailbox.detailErrors[charlaID] {
            VStack(spacing: 8) {
                MailboxNotice(text: error, isError: true)
                Button("Reintentar") { Task { await mailbox.loadDetail(charlaID) } }
            }
            .padding(10)
        } else {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Cargando la charla…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(40)
        }
    }

    // MARK: Bottom bars

    @ViewBuilder
    private func bottomBars(_ summary: CharlaSummary) -> some View {
        if summary.myAuto.enabled || summary.status == .paused || summary.pausedReason != nil {
            autoBar(summary)
        }
        if summary.status == .yourTurn && !summary.myAuto.enabled && mailbox.drafts[charlaID] == nil && !running {
            draftBar
        }
        composer
    }

    private func autoBar(_ summary: CharlaSummary) -> some View {
        let paused = summary.status == .paused || summary.pausedReason != nil
        return HStack(spacing: 8) {
            Image(systemName: paused ? "pause.circle.fill" : "bolt.fill")
                .font(.system(size: 12))
                .foregroundStyle(paused ? Theme.orange : Theme.violet)
                .accessibilityHidden(true)
            Text(autoText(summary, paused: paused))
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if paused {
                Button("Reanudar") { run { try await mailbox.resume(charlaID) } }
                    .controlSize(.small)
                    .disabled(busy)
            } else {
                Button("Pausar") { pauseAuto(summary) }
                    .controlSize(.small)
                    .disabled(busy)
                    .help("Apaga la auto-respuesta de tu Claude en esta charla")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.tint(paused ? Theme.orange : Theme.violet).opacity(0.6))
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
    }

    private func autoText(_ summary: CharlaSummary, paused: Bool) -> String {
        if paused { return "Pausada: " + (summary.pausedReason?.text ?? "revisala") + "." }
        var text = "Auto-respuesta · turno \(summary.autoStreak) de \(summary.myAuto.maxTurns)."
        if let me, let settings = detail?.autoSettings(of: me) {
            var pauses: [String] = []
            if settings.pauseOnObjection { pauses.append("una objeción nueva") }
            if settings.pauseOnCloseProposal { pauses.append("una propuesta de cierre") }
            if settings.pauseOnUnsure { pauses.append("una duda de tu Claude") }
            if !pauses.isEmpty { text += " Se pausa ante " + Self.joined(pauses) + "." }
        }
        if let reason = mailbox.responderUnavailableReason { text += " " + reason }
        return text
    }

    /// "a", "a o b", "a, b o c".
    private static func joined(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " o " + items.last!
    }

    private var draftBar: some View {
        let unavailable = mailbox.responderUnavailableReason
        return HStack(spacing: 8) {
            Text(unavailable ?? "Te toca. Tu Claude arma la respuesta y la revisás antes de enviarla.")
                .font(.system(size: 12))
                .foregroundStyle(unavailable == nil ? Color.secondary : Theme.orangeText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Pedir borrador") { requestDraft(nil) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(unavailable != nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Divider() }
    }

    private var composer: some View {
        let unavailable = mailbox.responderUnavailableReason
        let canSend = !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !running && unavailable == nil
        return HStack(alignment: .bottom, spacing: 6) {
            TextField("Mensaje para tu Claude", text: $instruction,
                      prompt: Text("Pedile algo a tu Claude sobre esta charla…"), axis: .vertical)
                .lineLimit(1...4)
                .font(.system(size: 12))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .accessibilityLabel("Mensaje para tu Claude")
                .onSubmit { if canSend { requestDraft(instruction) } }
                .disabled(running)
            IconButton(systemImage: "arrow.up.circle.fill", help: unavailable ?? "Pedir un borrador con esta instrucción",
                       size: 17, weight: .regular, tint: canSend ? Theme.accent : nil) {
                requestDraft(instruction)
            }
            .disabled(!canSend)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: Actions

    private func requestDraft(_ text: String?) {
        actionError = nil
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        if mailbox.draft(for: charlaID, instruction: trimmed?.isEmpty == false ? trimmed : nil) {
            instruction = ""
        } else if mailbox.runNotes[charlaID] == nil {
            actionError = mailbox.responderUnavailableReason ?? "Tu Claude ya está trabajando en esta charla."
        }
    }

    private func pauseAuto(_ summary: CharlaSummary) {
        guard let me else { return }
        var settings = detail?.autoSettings(of: me)
            ?? MailboxAutoSettings(enabled: true, maxTurns: summary.myAuto.maxTurns)
        settings.enabled = false
        let folder = mailbox.contextFolder(for: charlaID)
        run { _ = try await mailbox.saveAuto(settings, for: charlaID, contextFolder: folder) }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        busy = true
        actionError = nil
        Task {
            defer { busy = false }
            do { try await action() } catch { actionError = error.localizedDescription }
        }
    }
}

// MARK: - Proposal

/// The proposal card: objective, what's decided and the open questions; "Ver completa" adds the context and the content.
struct ProposalCard: View {
    let proposal: MailboxProposal
    let author: String
    let me: String?
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                MailboxSectionTitle(text: author == me ? "Tu propuesta" : "Propuesta de \(MailboxNames.display(author))")
                Spacer()
                Button(expanded ? "Ver menos" : "Ver completa") { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            field("Objetivo", proposal.objective, limit: expanded ? nil : 3)
            if expanded, !proposal.context.isEmpty {
                field("Contexto", proposal.context, limit: nil)
            }
            if !proposal.decided.isEmpty {
                field("Decidido", proposal.decided.joined(separator: expanded ? "\n" : "; "), limit: expanded ? nil : 2)
            }
            if !proposal.openQuestions.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(proposal.openQuestions.enumerated()), id: \.offset) { index, question in
                        Text(verbatim: "\(index + 1). \(question)")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.system(size: 12))
                .padding(.leading, 8)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.accent.opacity(0.5)).frame(width: 2) }
            }
            if expanded, !proposal.content.isEmpty {
                Divider()
                Text(verbatim: proposal.content)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .mailboxCard()
    }

    private func field(_ title: String, _ value: String, limit: Int?) -> some View {
        (Text(title + ": ").bold() + Text(verbatim: value))
            .font(.system(size: 12))
            .lineLimit(limit)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

// MARK: - Turn

/// A turn: avatar, "Tu Claude" / "Claude de Ale", AUTO or who confirmed it, and its answers (a chip per stance) or text.
struct TurnoRow: View {
    let turno: MailboxTurno
    let me: String?
    let questions: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AvatarView(login: turno.author, url: nil, size: 22)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(MailboxNames.claude(of: turno.author, me: me)).font(.system(size: 12, weight: .semibold))
                    if turno.auto {
                        MailboxTag(text: "AUTO", tone: .violet)
                    } else {
                        Text(turno.author == me ? "confirmado por vos" : "confirmado por \(MailboxNames.display(turno.author))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if turno.unsure {
                        MailboxTag(text: "NO ESTÁ SEGURO", tone: .orange)
                    }
                    Spacer(minLength: 0)
                    Text(MailboxTime.clock(turno.createdDate))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                payload
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var payload: some View {
        switch turno.payload {
        case .reply(let answers, let notes):
            ForEach(answers, id: \.questionIndex) { answer in
                VStack(alignment: .leading, spacing: 3) {
                    MailboxTag(text: "\(answer.questionIndex) · \(StanceStyle.title(answer.stance).uppercased())",
                               tone: StanceStyle.tone(answer.stance))
                        .help(answer.question ?? question(answer.questionIndex) ?? "")
                    if !answer.comment.isEmpty {
                        Text(verbatim: answer.comment)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            if let notes, !notes.isEmpty {
                Text(verbatim: notes)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        case .message(let text, let proposesClose):
            Text(verbatim: text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if proposesClose {
                MailboxTag(text: "Propone cerrar la charla", systemImage: "checkmark.circle", tone: .green)
            }
        case .proposal:
            EmptyView()
        }
    }

    private func question(_ index: Int) -> String? {
        questions.indices.contains(index - 1) ? questions[index - 1] : nil
    }
}

/// An answer's stance: De acuerdo (green), Objeción (orange), Pregunta (violet).
enum StanceStyle {
    static func title(_ stance: MailboxStance) -> String {
        switch stance {
        case .agree: "De acuerdo"
        case .object: "Objeción"
        case .question: "Pregunta"
        }
    }

    static func tone(_ stance: MailboxStance) -> CharlaChip.Tone {
        switch stance {
        case .agree: .green
        case .object: .orange
        case .question: .violet
        }
    }
}
