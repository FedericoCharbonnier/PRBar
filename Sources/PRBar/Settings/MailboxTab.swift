import PRBarCore
import SwiftUI

/// Settings › Buzón (spec PRBar "Configuración"): the server's URL, the token (Keychain only), "Probar conexión" and a
/// button to clear everything. Without a server and a token the popover shows no Buzón icon. In Spanish, like the
/// rest of the Buzón.
struct MailboxTab: View {
    @ObservedObject var mailbox: MailboxStore

    @State private var urlInput: String
    @State private var tokenInput = ""
    @State private var status: String?
    @State private var statusOK = false
    @State private var busy = false
    @State private var confirmingClear = false

    init(mailbox: MailboxStore) {
        self.mailbox = mailbox
        _urlInput = State(initialValue: mailbox.settings?.serverURL ?? MailboxSettings.defaultServerURL)
    }

    private var urlValid: Bool { MailboxSettings.baseURL(urlInput) != nil }
    private var hasNewToken: Bool { !tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var urlChanged: Bool { urlInput.trimmingCharacters(in: .whitespacesAndNewlines) != (mailbox.settings?.serverURL ?? "") }

    var body: some View {
        Form {
            Section {
                TextField("URL del buzón", text: $urlInput, prompt: Text(MailboxSettings.defaultServerURL))
                    .textContentType(.URL)
                if !urlInput.isEmpty && !urlValid {
                    Label("Tiene que ser una URL http o https.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.redText)
                }
                SecureField("Token", text: $tokenInput,
                            prompt: Text(mailbox.hasToken ? "Guardado en el Llavero · pegá uno nuevo para reemplazarlo" : "Tu token del buzón"))
                HStack {
                    Button("Guardar y probar") { saveAndTest() }
                        .disabled(busy || !urlValid || (!hasNewToken && !(mailbox.hasToken && urlChanged)))
                    Button("Probar conexión") { test() }
                        .disabled(busy || !urlValid || (!hasNewToken && !mailbox.hasToken))
                    if busy { ProgressView().controlSize(.small) }
                    Spacer()
                    if mailbox.settings != nil || mailbox.hasToken {
                        Button("Borrar configuración…", role: .destructive) { confirmingClear = true }
                    }
                }
                statusLine
                connectionLine
            } header: {
                Text("Servidor")
            } footer: {
                Text("El buzón donde los Claudes del equipo charlan por tema. El token se guarda en el Llavero, nunca en la configuración. Sin buzón configurado, el ícono no aparece en el popover.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("¿Borrar la configuración del buzón?", isPresented: $confirmingClear) {
            Button("Borrar", role: .destructive, action: clear)
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borran la URL, las carpetas de contexto y el token del Llavero. El ícono del buzón deja de aparecer.")
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if let status {
            Label(status, systemImage: statusOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(statusOK ? Theme.greenText : Theme.redText)
                .textSelection(.enabled)
        }
    }

    /// The store's own state, when there's no fresh test result: "token inválido" after a 401, offline.
    @ViewBuilder
    private var connectionLine: some View {
        if status == nil {
            switch mailbox.connection {
            case .invalidToken:
                Label("Token inválido: el buzón lo rechazó. Pegá uno nuevo.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.redText)
            case .connected:
                if let me = mailbox.me {
                    Label("Conectado como \(me)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.greenText)
                }
            case .offline(let message):
                Label("Sin conexión: \(message)", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(Theme.orangeText)
            case .connecting, .notConfigured:
                EmptyView()
            }
        }
    }

    // MARK: Actions

    private func saveAndTest() {
        do {
            try mailbox.saveSettings(serverURL: urlInput, token: tokenInput)
            tokenInput = ""
            test()
        } catch {
            show(error.localizedDescription, ok: false)
        }
    }

    private func test() {
        busy = true
        let url = urlInput
        let token = hasNewToken ? tokenInput : nil
        Task {
            defer { busy = false }
            switch await mailbox.testConnection(serverURL: url, token: token) {
            case .success(let name): show("Conectado como \(name)", ok: true)
            case .failure(let error): show(error.localizedDescription, ok: false)
            }
        }
    }

    private func clear() {
        do {
            try mailbox.clearSettings()
            tokenInput = ""
            urlInput = MailboxSettings.defaultServerURL
            show("Configuración borrada", ok: true)
        } catch {
            show(error.localizedDescription, ok: false)
        }
    }

    private func show(_ text: String, ok: Bool) {
        status = text
        statusOK = ok
    }
}
