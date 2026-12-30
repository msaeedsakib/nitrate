import SwiftUI

/// The versions from before each change by the agent and those the user left by going back.
struct EarlierVersions: View {
    @Local private var chosen: Int?
    let versions: [VersionInfo]
    let goBack: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Earlier versions").font(.headline)
            if versions.isEmpty {
                Text(
                    "No earlier versions yet. Nitrate keeps a copy each time your agent changes the video or you go back to an earlier version."
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                List(versions, id: \.number, selection: $chosen) { version in
                    if let replaced = version.replaced {
                        Text("Replaced on \(replaced.formatted(date: .abbreviated, time: .shortened))")
                            .monospacedDigit()
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .environment(\.defaultMinListRowHeight, 28)
                .frame(height: Double(min(10, versions.count)) * 28 + 20)
                .padding(.horizontal, -10)
                .padding(.vertical, -8)
                Button("Go back to this version") { chosen.map(goBack) }
                    .buttonStyle(.borderedProminent)
                    .disabled(chosen == nil)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(16)
        .frame(width: 320)
        .onAppear { chosen = versions.first?.number }
    }
}
