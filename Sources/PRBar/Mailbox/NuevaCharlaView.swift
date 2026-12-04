import PRBarCore
import SwiftUI

/// Nueva charla (spec PRBar "UI" 5): participants, title, what to review in free text and an optional context folder.
/// "Armar propuesta" asks my Claude for the proposal; it comes back as an editable preview; Enviar creates the charla.
struct NuevaCharlaView: View {
    @ObservedObject var mailbox: MailboxStore
    @ObservedObject var nav: MailboxNavigation
    let maxHeight: CGFloat

    @State private var users: [String] = []
    @State private var usersError: String?
    @State private var loadingUsers = true
    @State private var selected: Set<String> = []
    @State private var title = ""
    @State private var request = ""
    @State private var folder: String?
    /// "Armar propuesta" was pressed on this screen: a proposal left from another visit isn't shown.
    @State private var requested = false
    // The editable preview.
    @State private var objective = ""
    @State private var context = ""
    @State private var decided = ""
    @State private var questions = ""
    @State private var content = ""
    @State private var sending = false
    @State private var sendError: String?

    /// Snapshot mode: the form already filled in (and the preview, if `requested`).
    struct Prefill {
        var users: [String]
        var selected: Set<String>
        var title: String
        var request: String
        var folder: String?
        var requested: Bool
    }

    static var prefill: Prefill?

    private var drafting: Bool { mailbox.isRunning(MailboxStore.newCharlaKey) }
    private var showsPreview: Bool { requested && mailbox.proposalDraft != nil }

    var body: some View {
        VStack(spacing: 0) {
            MailboxScreenHeader(backHelp: "Volver a las charlas", title: "Nueva charla",
                                subtitle: showsPreview ? "Revisá la propuesta antes de enviarla" : nil) {
                mailbox.discardProposalDraft()
                nav.back()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if showsPreview { preview } else { form }
                }
                .padding(12)
            }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            bottomBar
        }
        .task { await setUp() }
        .onChange(of: mailbox.proposalDraft, initial: true) { _, proposal in
            guard let proposal else { return }
            objective = proposal.objective
            context = proposal.context
            decided = proposal.decided.joined(separator: "\n")
            questions = proposal.openQuestions.joined(separator: "\n")
            content = proposal.content
        }
    }

    // MARK: Form

    @ViewBuilder
    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            MailboxSectionTitle(text: "Con quién")
            if loadingUsers {
                ProgressView().controlSize(.small)
            } else if let usersError {
                MailboxNotice(text: usersError, isError: true)
            } else if users.isEmpty {
                Text("No hay nadie más en el buzón.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(users, id: \.self) { user in participantChip(user) }
                }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            MailboxSectionTitle(text: "Título")
            TextField("Título", text: $title, prompt: Text("Ej.: Migrar el cron de reportes a una cola"))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .labelsHidden()
                .accessibilityLabel("Título")
        }
        VStack(alignment: .leading, spacing: 6) {
            MailboxSectionTitle(text: "¿Qué querés que revisen?")
            MailboxTextEditor(label: "Qué querés que revisen", text: $request,
                              prompt: "Contale a tu Claude el tema, lo que ya decidiste y qué dudas tenés.", lines: 4)
        }
        VStack(alignment: .leading, spacing: 6) {
            MailboxSectionTitle(text: "Carpeta de contexto (opcional)")
            MailboxFolderRow(path: $folder)
        }
        if drafting {
            MailboxTypingLine(text: "Tu Claude está armando la propuesta…")
        }
        if let error = mailbox.proposalError, requested {
            MailboxNotice(text: error, isError: true)
        }
        if let reason = mailbox.responderUnavailableReason {
            MailboxNotice(text: reason)
        }
    }

    private func participantChip(_ user: String) -> some View {
        let on = selected.contains(user)
        return Button {
            if on { selected.remove(user) } else { selected.insert(user) }
        } label: {
            HStack(spacing: 5) {
                AvatarView(login: user, url: nil, size: 16)
                Text(MailboxNames.display(user)).font(.system(size: 12, weight: .medium))
                if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
            }
            .foregroundStyle(on ? Theme.accent : .primary)
            .padding(.leading, 3)
            .padding(.trailing, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(on ? Theme.tint(Theme.accent) : Color.primary.opacity(0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(MailboxNames.display(user))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Preview

    @ViewBuilder
    private var preview: some View {
        HStack(spacing: 6) {
            Text("Para \(MailboxNames.list(selected.sorted()))").font(.system(size: 12, weight: .semibold))
            Text("·").foregroundStyle(.secondary)
            Text(verbatim: title).font(.system(size: 12)).lineLimit(1)
        }
        editor("Objetivo", text: $objective, lines: 2)
        editor("Contexto", text: $context, lines: 3)
        editor("Decidido (uno por línea)", text: $decided, lines: 2)
        editor("Preguntas abiertas (una por línea)", text: $questions, lines: 3)
        editor("Contenido", text: $content, lines: 4)
        if let sendError { MailboxNotice(text: sendError, isError: true) }
    }

    private func editor(_ label: String, text: Binding<String>, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            MailboxSectionTitle(text: label)
            MailboxTextEditor(label: label, text: text, lines: lines)
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack {
            if showsPreview {
                Button("Volver a editar") { mailbox.discardProposalDraft() }
                    .disabled(sending)
                Spacer()
                Button("Enviar") { send() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(sending || objective.trimmed.isEmpty || lines(questions).isEmpty)
            } else {
                Text("Tu Claude arma la propuesta; la revisás antes de enviarla.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Armar propuesta") { draftProposal() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canDraft)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var canDraft: Bool {
        !selected.isEmpty && !title.trimmed.isEmpty && !request.trimmed.isEmpty && !drafting
            && mailbox.responderUnavailableReason == nil
    }

    // MARK: Actions

    private func setUp() async {
        if let prefill = Self.prefill {
            users = prefill.users
            selected = prefill.selected
            title = prefill.title
            request = prefill.request
            folder = prefill.folder
            requested = prefill.requested
            loadingUsers = false
            return
        }
        // A proposal left from an earlier visit belongs to a form that's gone.
        if !drafting { mailbox.discardProposalDraft() }
        requested = drafting
        do {
            users = try await mailbox.users().sorted()
            usersError = nil
        } catch {
            usersError = error.localizedDescription
        }
        loadingUsers = false
    }

    private func draftProposal() {
        requested = true
        mailbox.draftProposal(to: selected.sorted(), title: title.trimmed, request: request.trimmed, contextFolder: folder)
    }

    private func send() {
        sending = true
        sendError = nil
        let proposal = MailboxProposal(objective: objective.trimmed, context: context.trimmed, decided: lines(decided),
                                       openQuestions: lines(questions), content: content.trimmed)
        let to = selected.sorted()
        let title = self.title.trimmed
        let folder = self.folder
        Task {
            defer { sending = false }
            do {
                let id = try await mailbox.createCharla(to: to, title: title, proposal: proposal, contextFolder: folder)
                nav.show(charla: id)
            } catch {
                sendError = error.localizedDescription
            }
        }
    }

    private func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
            .filter { !$0.isEmpty }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
