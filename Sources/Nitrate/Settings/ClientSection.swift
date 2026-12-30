import SwiftUI

/// The user's Google API client, or the fields for it with the steps for making one. Only the last characters of its secret
/// are ever shown.
struct ClientSection: View {
    @Local private var id = ""
    @Local private var secret = ""
    @Local private var isReplacing = false
    @Local private var missing: Missing?
    @Local private var warns = false
    /// Why the client could not be saved or removed.
    @Local private var problem: String?
    let channels: Channels

    private enum Missing {
        case id, secret
    }

    private static let steps = [
        "In the Google Cloud console, open the project picker and click New Project.",
        "Name your project, click Create, then select the new project.",
        "Open APIs & Services → Library and search for YouTube Data API v3.",
        "Click YouTube Data API v3, then Enable.",
        "Open Google Auth Platform → Branding and click Get Started.",
        "Enter an app name, choose a user support email and click Next.",
        "Under Audience, choose External so you can connect channels from different Google accounts. Click Next.",
        "Under Contact Information, enter your email address and click Next.",
        "Review Google’s policy. If you agree, check the box, click Continue, then Create.",
        "Open Data Access → Add or Remove Scopes. Select https://www.googleapis.com/auth/youtube, then click Update.",
        "Open Audience, click Publish app and confirm. Check that Publishing status says In production.",
        "Open Clients and click Create Client.",
        "Under Application type, choose Desktop app. Name the client and click Create.",
        "Before you close Google’s window, copy the client ID and secret into Nitrate and click Save.",
    ]

    var body: some View {
        Section {
            if let client = channels.client, !isReplacing {
                LabeledContent("Client ID") { Text(client.id).textSelection(.enabled) }
                LabeledContent("Client secret", value: "Saved in Keychain, ending in \(client.ending)")
                HStack {
                    Spacer()
                    Button("Replace client…") {
                        problem = nil
                        isReplacing = true
                    }
                    Button("Remove client…") { warned(remove) }
                }
                .alert("Remove the Google API client?", isPresented: $warns) {
                    Button("Remove", role: .destructive, action: remove)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    warning
                }
            } else {
                entry
            }
            if let problem = problem ?? channels.keychainProblem.map(Self.keychainText) { Warning(text: problem) }
        } header: {
            Text("Google API client")
        } footer: {
            if channels.client == nil {
                Text("To connect a YouTube channel, enter the client ID and secret from your Google Cloud project.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if channels.client == nil || isReplacing {
            Section("How to make a Google API client") {
                VStack(spacing: 8) {
                    ForEach(Self.steps.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 24, alignment: .trailing)
                            Text(verbatim: Self.steps[index])
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                Button("Open Google Cloud console…") { Outside.open(URL(string: "https://console.cloud.google.com/")!) }
                    .buttonStyle(.link)
            }
        }
    }

    @ViewBuilder private var entry: some View {
        TextField("Client ID", text: $id, prompt: Text("Paste your client ID"))
            .onSubmit(check)
        if missing == .id { Warning(text: "Enter your client ID.") }
        SecureField("Client secret", text: $secret, prompt: Text("Paste your client secret"))
            .onSubmit(check)
        if missing == .secret { Warning(text: "Enter your client secret.") }
        HStack {
            Spacer()
            if isReplacing { Button("Cancel", action: close) }
            Button("Save", action: check).buttonStyle(.borderedProminent)
        }
        .alert("Replace the Google API client?", isPresented: $warns) {
            Button("Replace", role: .destructive, action: save)
            Button("Cancel", role: .cancel) {}
        } message: {
            warning
        }
    }

    private var warning: Text {
        Text(
            "Nitrate will delete the saved sign-ins from Keychain. You’ll need to sign in again for every channel. Your videos and channel identities will stay in Nitrate."
        )
    }

    /// Asks first when channels would lose their sign-ins.
    private func warned(_ change: () -> Void) {
        if channels.list.contains(where: { $0.status == .connected }) { warns = true } else { change() }
    }

    private func check() {
        id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        missing = id.isEmpty ? .id : secret.isEmpty ? .secret : nil
        if missing == nil { warned(save) }
    }

    private func save() {
        do {
            try channels.enterClient(id: id, secret: secret)
            close()
        } catch {
            problem = "Couldn’t save the Google API client. \(error.localizedDescription)"
        }
    }

    private func remove() {
        do {
            try channels.removeClient()
            problem = nil
        } catch {
            problem = "Couldn’t remove the Google API client. \(error.localizedDescription)"
        }
    }

    private func close() {
        id = ""
        secret = ""
        missing = nil
        problem = nil
        isReplacing = false
    }

    private static func keychainText(_ reason: String) -> String {
        "Nitrate couldn’t access the client secret in Keychain. \(reason)"
    }
}
