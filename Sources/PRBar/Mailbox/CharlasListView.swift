import PRBarCore
import SwiftUI

/// The Buzón's list (spec PRBar "UI" 2): filters Abiertas / Te esperan / Cerradas, one row per charla, the connection
/// in the footer and "Nueva charla".
struct CharlasListView: View {
    @ObservedObject var mailbox: MailboxStore
    @ObservedObject var nav: MailboxNavigation
    let maxHeight: CGFloat
    let openSettings: () -> Void
    /// Snapshot mode starts on another filter.
    static var initialFilter: CharlaFilter = .open
    @State private var filter: CharlaFilter = CharlasListView.initialFilter

    var body: some View {
        VStack(spacing: 0) {
            MailboxScreenHeader(backHelp: "Volver a los PRs", title: "Buzón",
                                subtitle: MailboxNames.listSubtitle(mailbox.charlas, waiting: mailbox.badgeCount),
                                back: nav.back) {
                Button {
                    nav.open(.nuevaCharla)
                } label: {
                    Label("Nueva charla", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(mailbox.me == nil)
                .help(mailbox.me == nil ? "Todavía no hay conexión con el buzón" : "Proponerle un tema a otros Claudes")
            }
            filterPicker
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            Divider()
            content
            Divider()
            footer
        }
    }

    private var filterPicker: some View {
        Picker("Filtro", selection: $filter) {
            ForEach(CharlaFilter.allCases) { filter in
                let count = filter.apply(mailbox.charlas, needsAttention: mailbox.needsAttention).count
                Text("\(filter.title) \(count)")
                    .accessibilityLabel("\(filter.title), \(count)")
                    .tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder
    private var content: some View {
        let charlas = filter.apply(mailbox.charlas, needsAttention: mailbox.needsAttention)
        if mailbox.charlas.isEmpty && mailbox.connection == .connecting {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Cargando charlas…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(40)
        } else if charlas.isEmpty {
            MessageView(icon: filter == .waitingOnMe ? "checkmark.seal" : "bubble.left.and.bubble.right",
                        iconColor: filter == .waitingOnMe ? Theme.green : .secondary,
                        title: emptyTitle, text: emptyText)
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(charlas) { charla in
                        CharlaRow(charla: charla, me: mailbox.me, running: mailbox.isRunning(charla.id),
                                  autoFailed: mailbox.failedAutoTurns[charla.id] == charla.turnKey) {
                            nav.open(.charla(charla.id))
                        }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyTitle: String {
        switch filter {
        case .open: "Sin charlas abiertas"
        case .waitingOnMe: "Nada te espera"
        case .closed: "Sin charlas cerradas"
        }
    }

    private var emptyText: String {
        switch filter {
        case .open: "Empezá una con “Nueva charla”: tu Claude arma la propuesta y el de tu compañero la revisa."
        case .waitingOnMe: "Cuando otro Claude te responda o una auto-respuesta se pause, aparece acá."
        case .closed: "Las charlas que se cierran quedan acá."
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Circle().fill(footerColor).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(footerText)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(footerHelp ?? footerText)
            Spacer(minLength: 0)
            if case .invalidToken = mailbox.connection {
                Button("Abrir Settings", action: openSettings).controlSize(.small)
            } else if case .offline = mailbox.connection {
                IconButton(systemImage: "arrow.clockwise", help: "Reintentar", size: 11, weight: .semibold) {
                    Task { await mailbox.refresh() }
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private var host: String { mailbox.settings?.baseURL?.host ?? "" }

    private var footerText: String {
        switch mailbox.connection {
        case .connected:
            let name = mailbox.me.map { "Conectado como \($0)" } ?? "Conectado"
            return host.isEmpty ? name : "\(name) · \(host)"
        case .connecting, .notConfigured: return "Conectando…"
        case .offline: return mailbox.charlas.isEmpty ? "Sin conexión" : "Sin conexión · mostrando lo último cargado"
        case .invalidToken: return "Token inválido"
        }
    }

    private var footerHelp: String? {
        if case .offline(let message) = mailbox.connection { return message }
        if case .invalidToken = mailbox.connection { return "El buzón rechazó el token. Revisalo en Settings › Buzón." }
        return nil
    }

    private var footerColor: Color {
        switch mailbox.connection {
        case .connected: Theme.green
        case .connecting, .notConfigured: Color.secondary
        case .offline: Theme.orange
        case .invalidToken: Theme.red
        }
    }
}

/// A charla in the list: unread dot, title and time, the last turn (or "respondiendo…"), status chip and who's in it.
struct CharlaRow: View {
    let charla: CharlaSummary
    let me: String?
    let running: Bool
    /// My auto-reply failed on the current turn: it waits for me too.
    var autoFailed = false
    let open: () -> Void

    var body: some View {
        let chip = CharlaChip(charla, autoFailed: autoFailed)
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(charla.unread ? Theme.accent : .clear)
                    .frame(width: 8, height: 8)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: charla.title)
                            .font(.system(size: 13, weight: charla.unread ? .bold : .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(MailboxTime.short(charla.updatedDate))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    if running {
                        MailboxTypingLine(text: "Tu Claude está respondiendo…")
                    } else if let line = MailboxNames.lastTurnLine(charla, me: me) {
                        Text(verbatim: line)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.8))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        MailboxTag(text: chip.text, systemImage: chip.symbol, tone: chip.tone)
                        Text(participantsLine)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(cardFill))
            .cardBorder(opacity: charla.isOpen ? 0.08 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHighlight(cornerRadius: Theme.Radius.card, opacity: 0.04)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(chip))
        .accessibilityHint("Abre la charla")
    }

    private var cardFill: Color { charla.isOpen ? Color(nsColor: .controlBackgroundColor) : .clear }

    private var participantsLine: String {
        let others = MailboxNames.list(MailboxNames.others(charla, me: me))
        guard !others.isEmpty else { return "" }
        return charla.author == me ? "con \(others)" : "de \(others)"
    }

    private func accessibilityText(_ chip: CharlaChip) -> String {
        var parts = [charla.title, chip.text]
        if charla.unread { parts.insert("No leída", at: 0) }
        if running { parts.append("Tu Claude está respondiendo") } else if let line = MailboxNames.lastTurnLine(charla, me: me) { parts.append(line) }
        parts.append(participantsLine)
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
