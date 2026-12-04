import PRBarCore
import SwiftUI

/// Auto-respuesta of one charla (spec PRBar "UI" 6): my switch, the others' auto (read-only), the maximum of turns
/// (1–20), the three pauses and the context folder. Guardar sends it (`PUT …/auto`); the folder is kept locally.
struct AutoReplyView: View {
    @ObservedObject var mailbox: MailboxStore
    @ObservedObject var nav: MailboxNavigation
    let charlaID: String
    let maxHeight: CGFloat

    @State private var settings = MailboxAutoSettings()
    @State private var folder: String?
    @State private var loaded = false
    @State private var saving = false
    @State private var error: String?

    private var detail: CharlaDetail? { mailbox.details[charlaID] }
    private var summary: CharlaSummary? { mailbox.charlas.first { $0.id == charlaID } ?? detail?.summary }
    private var me: String? { mailbox.me }

    var body: some View {
        VStack(spacing: 0) {
            MailboxScreenHeader(backHelp: "Volver a la charla", title: "Auto-respuesta", subtitle: summary?.title,
                                back: nav.back)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    mineAndOthers
                    turnsCard
                    pausesCard
                    VStack(alignment: .leading, spacing: 6) {
                        MailboxSectionTitle(text: "Contexto de mi Claude")
                        MailboxFolderRow(path: $folder).mailboxCard()
                    }
                    if let reason = mailbox.responderUnavailableReason {
                        MailboxNotice(text: reason)
                    }
                    if let error { MailboxNotice(text: error, isError: true) }
                }
                .padding(12)
            }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Spacer()
                Button("Cancelar", action: nav.back)
                    .keyboardShortcut(.cancelAction)
                Button("Guardar") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || !loaded)
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .task(id: charlaID) {
            if detail == nil { await mailbox.loadDetail(charlaID) }
            load()
        }
    }

    // MARK: Sections

    private var mineAndOthers: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $settings.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mi Claude responde solo").font(.system(size: 13, weight: .semibold))
                        Text("PRBar corre tu Claude cuando llega un turno nuevo, sin pedirte confirmación.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .disabled(!settings.enabled && mailbox.responderUnavailableReason != nil)
                ForEach(others, id: \.self) { user in
                    Divider()
                    otherRow(user)
                }
            }
            .mailboxCard()
            if !others.isEmpty {
                Text("Cada uno decide solo por su Claude. \(MailboxNames.list(others)) \(others.count == 1 ? "ve" : "ven") este mismo estado en su PRBar.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func otherRow(_ user: String) -> some View {
        let auto = detail?.autoSettings(of: user)
        let on = auto?.enabled == true
        return HStack(spacing: 8) {
            AvatarView(login: user, url: nil, size: 20)
            Text(MailboxNames.claude(of: user, me: me)).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 4)
            if on, let auto {
                MailboxTag(text: "Auto · hasta \(auto.maxTurns)", systemImage: "bolt.fill", tone: .violet)
            } else {
                Text(auto == nil ? "Sin datos" : "Auto apagado").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(MailboxNames.claude(of: user, me: me)): \(on ? "auto activado por \(MailboxNames.display(user))" : "auto apagado")")
    }

    private var turnsCard: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Máximo de turnos automáticos").font(.system(size: 13, weight: .semibold))
                Text("Hasta \(MailboxAutoSettings.maxTurnsRange.upperBound). Si alguien interviene a mano, vuelve a 0.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text("\(settings.maxTurns)")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .frame(minWidth: 20)
                .accessibilityHidden(true)
            Stepper("Máximo de turnos automáticos", value: $settings.maxTurns, in: MailboxAutoSettings.maxTurnsRange)
                .labelsHidden()
                .accessibilityValue("\(settings.maxTurns)")
        }
        .mailboxCard()
        .disabled(!settings.enabled)
    }

    private var pausesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            MailboxSectionTitle(text: "Pausar y avisarme cuando")
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Aparece una objeción nueva", isOn: $settings.pauseOnObjection)
                Divider()
                Toggle("Alguien propone cerrar la charla", isOn: $settings.pauseOnCloseProposal)
                Divider()
                Toggle("Mi Claude no está seguro de qué responder", isOn: $settings.pauseOnUnsure)
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 12))
            .mailboxCard()
            .disabled(!settings.enabled)
        }
    }

    private var others: [String] {
        guard let summary else { return [] }
        return MailboxNames.others(summary, me: me)
    }

    // MARK: Actions

    private func load() {
        guard !loaded else { return }
        if let me, let mine = detail?.autoSettings(of: me) {
            settings = mine
        } else if let summary {
            settings = MailboxAutoSettings(enabled: summary.myAuto.enabled, maxTurns: summary.myAuto.maxTurns)
        }
        folder = mailbox.contextFolder(for: charlaID)
        loaded = detail != nil || summary != nil
    }

    private func save() {
        saving = true
        error = nil
        let settings = self.settings
        let folder = self.folder
        Task {
            defer { saving = false }
            do {
                _ = try await mailbox.saveAuto(settings, for: charlaID, contextFolder: folder)
                nav.back()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
