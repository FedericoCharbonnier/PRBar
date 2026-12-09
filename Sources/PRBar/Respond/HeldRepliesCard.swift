import PRBarCore
import SwiftUI

/// Spec HR.2: las respuestas que PRBar no publicó porque su fix no hizo commit, al terminar la corrida. Cada una con el
/// motivo y su texto editable; "Post Reply Anyway" la publica (con confirmación) y "Retry Fix" vuelve a analizar el PR.
struct HeldRepliesCard: View {
    @ObservedObject var model: AppModel
    let record: RespondRecord
    /// "Retry Fix": un análisis nuevo (el comentario sigue sin respuesta en GitHub).
    let retry: (() -> Void)?

    @State private var texts: [String: String] = [:]
    @State private var posting: String?
    @State private var error: String?

    private var held: [HeldReply] { RespondHeldReplies.held(record) }

    var body: some View {
        let held = self.held
        if !held.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(held.count == 1 ? "1 Held Reply" : "\(held.count) Held Replies", systemImage: "pause.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.orangeText)
                Text("PRBar didn’t post these: their fix didn’t make a commit, and the reply may say it did. Edit and post it, or try the fix again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let error {
                    Text(error).font(.callout).foregroundStyle(Theme.redText).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(held, id: \.id) { reply in
                    if let item = record.draft.items.first(where: { $0.id == reply.id }) {
                        row(reply, item: item)
                    }
                }
                if let retry {
                    Button("Retry Fix", action: retry)
                        .disabled(posting != nil)
                        .help("Analyze the PR again: the comments without a reply come back")
                }
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.tint(Theme.orange)))
        }
    }

    private func row(_ reply: HeldReply, item: RespondItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RespondItemHeader(feedback: item.feedback)
            Text(reply.reason)
                .font(.subheadline)
                .foregroundStyle(Theme.orangeText)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: binding(reply))
                .font(.callout)
                .frame(minHeight: 54, maxHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.button).fill(Color(nsColor: .textBackgroundColor)))
                .accessibilityLabel("Reply to \(item.feedback.reviewer)")
            HStack {
                Spacer()
                Button(posting == reply.id ? "Posting…" : "Post Reply Anyway") { confirm(reply) }
                    .disabled(posting != nil || text(reply).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Asks for confirmation, then posts this reply as @\(record.draft.account)")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.button).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func text(_ reply: HeldReply) -> String { texts[reply.id] ?? reply.text }

    private func binding(_ reply: HeldReply) -> Binding<String> {
        Binding(get: { text(reply) }, set: { texts[reply.id] = $0 })
    }

    private func confirm(_ reply: HeldReply) {
        let text = self.text(reply)
        ConfirmAlert.present(title: "Post this reply as @\(record.draft.account)?",
                             message: "It was held: \(reply.reason). Make sure it doesn’t say the fix was made.",
                             action: "Post") {
            posting = reply.id
            error = nil
            Task {
                do {
                    try await model.postHeldReply(prID: record.draft.prID, itemID: reply.id, text: text)
                } catch {
                    self.error = error.localizedDescription
                }
                posting = nil
            }
        }
    }
}
