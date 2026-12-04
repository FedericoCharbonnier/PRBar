import PRBarCore
import SwiftUI

/// The draft my Claude wrote (spec PRBar "UI" 4), over the charla: an answer per open question (stance and comment)
/// or a free text, editable. Enviar posts it as a manual turn (`auto: false`); Descartar drops it.
struct DraftSheet: View {
    @ObservedObject var mailbox: MailboxStore
    let detail: CharlaDetail
    let me: String
    let maxHeight: CGFloat
    @State private var draft: MailboxTurnDraft
    @State private var sending = false
    @State private var error: String?

    init(mailbox: MailboxStore, detail: CharlaDetail, me: String, draft: MailboxTurnDraft, maxHeight: CGFloat) {
        self.mailbox = mailbox
        self.detail = detail
        self.me = me
        self.maxHeight = maxHeight
        _draft = State(initialValue: Self.normalized(draft, questions: detail.proposal?.openQuestions ?? []))
    }

    private var questions: [String] { detail.proposal?.openQuestions ?? [] }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.violet).accessibilityHidden(true)
                    Text("Borrador de tu Claude").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if draft.unsure {
                        MailboxTag(text: "NO ESTÁ SEGURO", tone: .orange)
                            .help("Tu Claude marcó que no está seguro: revisalo antes de enviar.")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 8)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch draft.kind {
                        case .reply: replyFields
                        case .message: messageFields
                        }
                        if let error { MailboxNotice(text: error, isError: true) }
                    }
                    .padding(12)
                }
                .frame(maxHeight: max(maxHeight - 40, 200))
                .fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack {
                    Text("Se publica como confirmado por vos.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Descartar") { mailbox.discardDraft(for: detail.id) }
                        .keyboardShortcut(.cancelAction)
                        .disabled(sending)
                    Button("Enviar") { send() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(sending || !canSend)
                }
                .controlSize(.small)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.popover, topTrailingRadius: Theme.Radius.popover))
            .shadow(color: .black.opacity(0.2), radius: 10, y: -2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Borrador de tu Claude")
    }

    // MARK: Fields

    @ViewBuilder
    private var replyFields: some View {
        ForEach(Array((draft.answers ?? []).enumerated()), id: \.offset) { offset, answer in
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: "\(answer.questionIndex). \(question(answer.questionIndex) ?? "")")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Postura", selection: stanceBinding(offset)) {
                    ForEach(MailboxStance.allCases, id: \.self) { stance in
                        Text(StanceStyle.title(stance)).tag(stance)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel("Postura sobre la pregunta \(answer.questionIndex)")
                MailboxTextEditor(label: "Respuesta a la pregunta \(answer.questionIndex)", text: commentBinding(offset),
                                  prompt: "Comentario")
            }
        }
        VStack(alignment: .leading, spacing: 5) {
            MailboxSectionTitle(text: "Notas generales")
            MailboxTextEditor(label: "Notas generales", text: Binding(
                get: { draft.generalNotes ?? "" }, set: { draft.generalNotes = $0 }
            ), prompt: "Opcional", lines: 1)
        }
    }

    @ViewBuilder
    private var messageFields: some View {
        MailboxTextEditor(label: "Mensaje", text: Binding(get: { draft.text ?? "" }, set: { draft.text = $0 }), lines: 4)
        Toggle("Proponer cerrar la charla", isOn: $draft.proposesClose)
            .toggleStyle(.checkbox)
            .font(.system(size: 12))
    }

    private func stanceBinding(_ offset: Int) -> Binding<MailboxStance> {
        Binding(get: { draft.answers?[offset].stance ?? .agree }, set: { draft.answers?[offset].stance = $0 })
    }

    private func commentBinding(_ offset: Int) -> Binding<String> {
        Binding(get: { draft.answers?[offset].comment ?? "" }, set: { draft.answers?[offset].comment = $0 })
    }

    private func question(_ index: Int) -> String? {
        questions.indices.contains(index - 1) ? questions[index - 1] : nil
    }

    private var canSend: Bool {
        switch draft.kind {
        case .reply: !(draft.answers ?? []).isEmpty
        case .message: !(draft.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: Send

    private func send() {
        if let problem = draft.problem(in: detail, me: me) {
            error = "No se puede enviar: \(problem)."
            return
        }
        sending = true
        error = nil
        let turno = draft.turno(auto: false)
        let charlaID = detail.id
        Task {
            defer { sending = false }
            do {
                _ = try await mailbox.send(turno, to: charlaID)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// A reply gets exactly one answer per open question, in order (the missing ones start as "De acuerdo" and empty),
    /// so every question can be edited.
    static func normalized(_ draft: MailboxTurnDraft, questions: [String]) -> MailboxTurnDraft {
        guard draft.kind == .reply, !questions.isEmpty else { return draft }
        var draft = draft
        let given = draft.answers ?? []
        draft.answers = questions.indices.map { offset in
            given.first { $0.questionIndex == offset + 1 }
                ?? MailboxAnswer(questionIndex: offset + 1, stance: .agree, comment: "")
        }
        return draft
    }
}
