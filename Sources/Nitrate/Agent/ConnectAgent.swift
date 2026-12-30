import SwiftUI

/// The page that shows how an agent is connected to the app.
struct ConnectAgent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let address = model.agentServer.address
        SwiftUI.Form {
            if case .failed(let reason) = model.agentServer.state {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Agents can’t connect to Nitrate").font(.headline)
                            Text(reason).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            Section {
                Copyable(title: "Claude Code", text: "claude mcp add --transport http --scope user nitrate \(address)")
                Copyable(title: "Codex", text: "codex mcp add nitrate --url \(address)")
                Copyable(title: "Other agents that support MCP", text: address)
            } header: {
                Text("Run the command for your agent in Terminal. You only need to do this once for all your projects.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Keep Nitrate open while your agent works. You can close the window, but don’t quit Nitrate.")
                    Text("If you quit Nitrate and open it again, you may need to type /mcp in Claude Code to reconnect.")
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

private struct Copyable: View {
    /// Which copy the button still tells of.
    @Local private var copied: UUID?
    let title: String
    let text: String

    var body: some View {
        let button = copied == nil ? "Copy" : "Copied"
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Outside.copy(text)
                copied = UUID()
            } label: {
                ZStack {
                    Text("Copied").hidden()
                    Text(button)
                }
            }
            .accessibilityLabel("\(button) \(title)")
        }
        .padding(.vertical, 4)
        .task(id: copied) {
            guard copied != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = nil
        }
    }
}
