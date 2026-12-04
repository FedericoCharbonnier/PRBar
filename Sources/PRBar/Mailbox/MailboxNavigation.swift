import PRBarCore
import SwiftUI

/// The Buzón's screens inside the popover (spec PRBar "UI"): `prs` (the PR list, an empty path) → `charlas` →
/// `charla(id)` → `auto(id)`; `nuevaCharla` from the list. The header's back arrow goes up one level.
enum MailboxRoute: Hashable {
    case charlas
    case charla(String)
    case auto(String)
    case nuevaCharla
}

@MainActor
final class MailboxNavigation: ObservableObject {
    @Published private(set) var path: [MailboxRoute] = []

    /// `nil`: the PR list.
    var current: MailboxRoute? { path.last }

    func open(_ route: MailboxRoute) {
        guard path.last != route else { return }
        path.append(route)
    }

    func back() {
        if !path.isEmpty { path.removeLast() }
    }

    /// A notification click, a charla just created: the list and that charla on top (back goes to the list).
    func show(charla id: String) {
        path = [.charlas, .charla(id)]
    }

    func reset() {
        path = []
    }
}

/// The popover's content: the PR list (`prs`) or the Buzón's screen on top of the path. It also takes the
/// notification clicks (`MailboxStore.openRequest`) to the charla.
struct MailboxHost<PRs: View>: View {
    @ObservedObject var mailbox: MailboxStore
    @ObservedObject var nav: MailboxNavigation
    let openSettings: () -> Void
    @ViewBuilder let prs: () -> PRs
    @Environment(\.popoverAvailableHeight) private var availableHeight

    var body: some View {
        Group {
            if mailbox.isConfigured, let route = nav.current {
                screen(route)
                    .frame(width: Theme.popoverWidth)
            } else {
                prs()
            }
        }
        .onChange(of: mailbox.openRequest, initial: true) { _, id in
            guard let id else { return }
            nav.show(charla: id)
            mailbox.openRequest = nil
        }
    }

    /// The scrolling part of every screen: up to `Theme.popoverMaxHeight` minus the screen's header and bars, less if
    /// the screen is short of room.
    private var scrollMaxHeight: CGFloat {
        let chrome: CGFloat = 150
        guard availableHeight.isFinite else { return Theme.popoverMaxHeight - chrome }
        return max(min(Theme.popoverMaxHeight, availableHeight) - chrome, 160)
    }

    @ViewBuilder
    private func screen(_ route: MailboxRoute) -> some View {
        switch route {
        case .charlas:
            CharlasListView(mailbox: mailbox, nav: nav, maxHeight: scrollMaxHeight, openSettings: openSettings)
        case .charla(let id):
            CharlaView(mailbox: mailbox, nav: nav, charlaID: id, maxHeight: scrollMaxHeight)
                .id(id)
        case .auto(let id):
            AutoReplyView(mailbox: mailbox, nav: nav, charlaID: id, maxHeight: scrollMaxHeight)
                .id(id)
        case .nuevaCharla:
            NuevaCharlaView(mailbox: mailbox, nav: nav, maxHeight: scrollMaxHeight)
        }
    }
}

/// The popover header's Buzón icon (spec "UI" 1): `bubble.left` with the red count of charlas waiting for me. Hidden
/// while the mailbox isn't configured.
struct MailboxHeaderButton: View {
    @ObservedObject var mailbox: MailboxStore
    let action: () -> Void

    var body: some View {
        if mailbox.isConfigured {
            let count = mailbox.badgeCount
            let help = count == 0 ? "Buzón" : "Buzón: \(count) \(count == 1 ? "charla te espera" : "charlas te esperan")"
            Button(action: action) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text(count > 99 ? "99+" : "\(count)")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3.5)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(Capsule().fill(Theme.red))
                                .offset(x: 4, y: -3)
                        }
                    }
            }
            .buttonStyle(.plain)
            .hoverHighlight(cornerRadius: Theme.Radius.button)
            .help(help)
            .accessibilityLabel(help)
        }
    }
}

// MARK: - Shared pieces

/// A Buzón screen's header: back arrow, title and subtitle, and an optional trailing control.
struct MailboxScreenHeader<Trailing: View>: View {
    let backHelp: String
    let title: String
    var subtitle: String?
    let back: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 6) {
            IconButton(systemImage: "chevron.left", help: backHelp, size: 13, weight: .semibold, action: back)
                .keyboardShortcut("[", modifiers: .command)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
    }
}

extension MailboxScreenHeader where Trailing == EmptyView {
    init(backHelp: String, title: String, subtitle: String? = nil, back: @escaping () -> Void) {
        self.init(backHelp: backHelp, title: title, subtitle: subtitle, back: back, trailing: { EmptyView() })
    }
}

/// A small colored label: a charla's status, a stance, AUTO.
struct MailboxTag: View {
    let text: String
    var systemImage: String?
    let tone: CharlaChip.Tone

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 8, weight: .bold)).accessibilityHidden(true)
            }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Self.foreground(tone))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 5).fill(Self.background(tone)))
    }

    static func foreground(_ tone: CharlaChip.Tone) -> Color {
        switch tone {
        case .orange: Theme.orangeText
        case .violet: Theme.violet
        case .green: Theme.greenText
        case .secondary: .secondary
        }
    }

    static func background(_ tone: CharlaChip.Tone) -> Color {
        switch tone {
        case .orange: Theme.tint(Theme.orange)
        case .violet: Theme.tint(Theme.violet)
        case .green: Theme.tint(Theme.green)
        case .secondary: Color.primary.opacity(0.07)
        }
    }
}

extension CharlaChip {
    var symbol: String? {
        switch self {
        case .auto: "bolt.fill"
        case .paused: "pause.fill"
        default: nil
        }
    }
}

/// "Claude de Ale está respondiendo…": three violet dots and the text.
struct MailboxTypingLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach([1.0, 0.6, 0.3], id: \.self) { opacity in
                    Circle().fill(Theme.violet.opacity(opacity)).frame(width: 5, height: 5)
                }
            }
            .accessibilityHidden(true)
            Text(text)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }
}

/// A Buzón card: the control background with a thin border.
extension View {
    func mailboxCard(padding: CGFloat = 10) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Color(nsColor: .controlBackgroundColor)))
            .cardBorder(opacity: 0.08)
    }
}

/// A notice inside a Buzón screen (a responder problem, an error): orange or red, selectable.
struct MailboxNotice: View {
    let text: String
    var isError = false

    var body: some View {
        Label {
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .font(.system(size: 12))
        .foregroundStyle(isError ? Theme.redText : Theme.orangeText)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.tint(isError ? Theme.red : Theme.orange)))
    }
}

/// The context folder (Nueva charla, Auto-respuesta): the path (or that there's none), Elegir… and Quitar.
struct MailboxFolderRow: View {
    @Binding var path: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                if let path {
                    Text((path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                    Spacer(minLength: 4)
                    Text("solo lectura").font(.caption).foregroundStyle(.secondary).fixedSize()
                } else {
                    Text("Sin carpeta: tu Claude solo ve la charla.").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if path != nil {
                    Button("Quitar") { path = nil }
                        .accessibilityLabel("Quitar la carpeta de contexto")
                }
                Button("Elegir…") { choose() }
                    .accessibilityLabel("Elegir la carpeta de contexto")
            }
            .controlSize(.small)
        }
    }

    @MainActor
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Elegí la carpeta que tu Claude puede leer en esta charla (solo lectura)."
        panel.prompt = "Usar esta carpeta"
        if let path { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        OpenPanel.present(panel) { url in path = url.path }
    }
}

/// A Buzón section title: "PAUSAR Y AVISARME CUANDO".
struct MailboxSectionTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A multi-line field of the Buzón's forms: grows with its text from `lines` up to 8 lines.
struct MailboxTextEditor: View {
    let label: String
    @Binding var text: String
    var prompt: String?
    var lines = 2

    var body: some View {
        TextField(label, text: $text, prompt: prompt.map { Text($0) }, axis: .vertical)
            .lineLimit(lines...max(lines, 8))
            .font(.system(size: 12))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .accessibilityLabel(label)
    }
}
