import PRBarCore
import SwiftUI

/// Settings › Jira: enable the sync, the Atlassian site + email, the API token (Keychain only), and a
/// per-repo table binding each repo to a Jira project and role. Mirrors `SlackTab`.
struct JiraTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var configStore: ConfigStore

    @State private var tokenInput = ""
    @State private var status: String?
    @State private var statusOK = false
    @State private var confirmingDelete = false

    private var settings: JiraSettings { configStore.config.jira }

    /// The repos of the enabled accounts, for the "add a binding" picker.
    private var configuredRepos: [RepoRef] {
        var seen = Set<String>()
        var repos: [RepoRef] = []
        for repo in configStore.config.accounts.filter(\.enabled).flatMap(\.repos) where seen.insert(repo.id).inserted {
            repos.append(repo.repo)
        }
        return repos
    }

    /// Configured repos not yet bound to a project.
    private var unboundRepos: [RepoRef] {
        let bound = Set(settings.repos.map(\.repo))
        return configuredRepos.filter { !bound.contains($0) }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Use Jira", isOn: Binding(
                    get: { settings.enabled },
                    set: { enabled in model.updateJiraConfig { $0.jira.enabled = enabled } }
                ))
            } footer: {
                footer("After each refresh, PRBar reads the Jira ticket of each open PR (from its branch or title) and suggests a forward status change you confirm in the popover. The API token is kept in the Keychain, never in config.json.")
            }

            siteSection
            tokenSection
            setupGuide
            reposSection
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .disabled(false)
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Site + email

    private var siteSection: some View {
        Section("Atlassian site") {
            TextField("Site", text: Binding(
                get: { settings.site },
                set: { value in model.updateJiraConfig { $0.jira.site = value.trimmingCharacters(in: .whitespaces) } }
            ), prompt: Text("your-team.atlassian.net"))
            TextField("Email", text: Binding(
                get: { settings.email },
                set: { value in model.updateJiraConfig { $0.jira.email = value.trimmingCharacters(in: .whitespaces) } }
            ), prompt: Text("you@company.com"))
        }
        .disabled(!settings.enabled)
    }

    // MARK: - API token

    private var tokenSection: some View {
        Section("API token") {
            SecureField(
                "API token", text: $tokenInput,
                prompt: Text(model.jiraHasToken ? "Saved in Keychain · paste a new one to replace it" : "Atlassian API token")
            )
            HStack {
                Button("Save") { saveToken() }
                    .disabled(tokenInput.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
                if model.jiraHasToken {
                    Button("Delete Token…", role: .destructive) { confirmingDelete = true }
                }
            }
            statusLine
        }
        .disabled(!settings.enabled)
        .confirmationDialog("Delete the Jira token?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive, action: deleteToken)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It’s removed from the Keychain, and PRBar stops reading Jira until you save a new one.")
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if let status {
            Label(status, systemImage: statusOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(statusOK ? Theme.greenText : Theme.redText)
        }
    }

    private var setupGuide: some View {
        Section {
            DisclosureGroup("How to get an API token") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. At id.atlassian.com/manage-profile/security/api-tokens → Create API token.")
                    Text("2. Copy the token and paste it above; PRBar authenticates as your email with it.")
                    Text("3. Add a binding for each repo below, with its Jira project key and role.")
                    Link("Open id.atlassian.com API tokens",
                         destination: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!)
                        .pointingHandCursor()
                        .padding(.top, 4)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            }
        }
        .disabled(!settings.enabled)
    }

    // MARK: - Repo bindings

    private var reposSection: some View {
        Section {
            if settings.repos.isEmpty {
                Text("No repos bound yet. Add one below.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(settings.repos) { binding in
                bindingRow(binding)
            }
            if !unboundRepos.isEmpty {
                Menu("Add Repo…") {
                    ForEach(unboundRepos, id: \.fullName) { repo in
                        Button(repo.fullName) { addBinding(repo) }
                    }
                }
            }
        } header: {
            Text("Repos")
        } footer: {
            footer("Each binding maps a repo to a Jira project key (e.g. TIME) and a role: back and front share one project; single is a one-repo project. A ticket only advances as far as its least-advanced PR.")
        }
        .disabled(!settings.enabled)
    }

    @ViewBuilder
    private func bindingRow(_ binding: JiraRepoBinding) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(binding.repo.fullName).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(role: .destructive) { removeBinding(binding) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Remove this binding")
            }
            HStack(spacing: 8) {
                TextField("Project", text: projectBinding(binding), prompt: Text("TIME"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                Picker("Role", selection: roleBinding(binding)) {
                    ForEach(JiraRepoRole.allCases, id: \.self) { role in
                        Text(roleLabel(role)).tag(role)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }
        }
        .padding(.vertical, 2)
    }

    private func roleLabel(_ role: JiraRepoRole) -> String {
        switch role {
        case .back: "Back"
        case .front: "Front"
        case .single: "Single"
        }
    }

    private func projectBinding(_ binding: JiraRepoBinding) -> Binding<String> {
        Binding(
            get: { current(binding)?.project ?? binding.project },
            set: { value in
                let project = value.uppercased().trimmingCharacters(in: .whitespaces)
                model.updateJiraConfig { config in
                    if let index = config.jira.repos.firstIndex(where: { $0.repo == binding.repo }) {
                        config.jira.repos[index].project = project
                    }
                }
            }
        )
    }

    private func roleBinding(_ binding: JiraRepoBinding) -> Binding<JiraRepoRole> {
        Binding(
            get: { current(binding)?.role ?? binding.role },
            set: { role in
                model.updateJiraConfig { config in
                    if let index = config.jira.repos.firstIndex(where: { $0.repo == binding.repo }) {
                        config.jira.repos[index].role = role
                    }
                }
            }
        )
    }

    private func current(_ binding: JiraRepoBinding) -> JiraRepoBinding? {
        settings.repos.first { $0.repo == binding.repo }
    }

    private func addBinding(_ repo: RepoRef) {
        model.updateJiraConfig { config in
            guard !config.jira.repos.contains(where: { $0.repo == repo }) else { return }
            config.jira.repos.append(JiraRepoBinding(repo: repo, project: "", role: .single))
        }
    }

    private func removeBinding(_ binding: JiraRepoBinding) {
        model.updateJiraConfig { config in
            config.jira.repos.removeAll { $0.repo == binding.repo }
        }
    }

    // MARK: - Token actions

    private func saveToken() {
        do {
            try model.saveJiraToken(tokenInput)
            tokenInput = ""
            show("Token saved", ok: true)
        } catch {
            show(error.localizedDescription, ok: false)
        }
    }

    private func deleteToken() {
        do {
            try model.saveJiraToken(nil)
            show("Token deleted", ok: true)
        } catch {
            show(error.localizedDescription, ok: false)
        }
    }

    private func show(_ message: String, ok: Bool) {
        status = message
        statusOK = ok
    }
}
