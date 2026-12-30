import SwiftUI

/// The window that looks for a newer version of the app and updates to it.
struct UpdateWindow: View {
    let updater: Updater
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch updater.state {
            case .checking: Answer { Text("Checking for updates").foregroundStyle(.secondary) }
            case .newest: Answer { Text("You have the latest version of Nitrate (\(updater.version.description)).") }
            case .notChecked(let reason):
                Answer { Warning(text: "Couldn’t check for updates. Your current version is still in place. \(reason)") }
            case .available(let release): Offer(updater: updater, release: release)
            }
            HStack {
                Spacer()
                Button("Close", action: close)
                    .keyboardShortcut(.cancelAction)
                    .disabled(updater.isInstalling)
                if case .available = updater.state {
                    Button("Update and restart", action: updater.update)
                        .keyboardShortcut(.defaultAction)
                        .disabled(updater.step != nil)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 440, minHeight: 360)
        .navigationTitle("Nitrate update")
    }
}

private struct AppIcon: View {
    let size: Double

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// What there is to say when there is nothing to choose.
private struct Answer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 14) {
            AppIcon(size: 80)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Offer: View {
    let updater: Updater
    let release: Release

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(size: 48)
            Text("Nitrate \(release.version.description) is available").font(.title2.bold())
        }
        if release.notes.isEmpty {
            Spacer(minLength: 0)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("What’s new").font(.headline)
                Notes(text: release.notes)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            switch updater.step {
            case nil:
                if let problem = updater.problem {
                    Warning(text: problem)
                } else {
                    Text(
                        "Nitrate will reopen after the update. Your videos, channels, settings, keys and sign-ins will stay as they are. Saves and uploads will resume."
                    )
                    .foregroundStyle(.secondary)
                }
            case .downloading(let share):
                ProgressView(value: share) { Text("Downloading Nitrate \(release.version.description)") }
                Text("Close this window to stop the download.").font(.callout).foregroundStyle(.secondary)
            case .unpacking: Text("Unpacking the update")
            case .verifying: Text("Checking the app’s signature")
            case .installing: Text("Installing Nitrate \(release.version.description)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 58,alignment: .topLeading)
    }
}

/// Release notes, with the headings, lists, links and bold words they have on GitHub.
private struct Notes: View {
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(text.split(whereSeparator: \.isNewline).enumerated()), id: \.offset) { _, line in
                    if let heading = line.wholeMatch(of: /#+\s+(.*)/)?.1 {
                        Text(Self.words(heading)).font(.headline).padding(.top, 4)
                    } else if let item = line.wholeMatch(of: /\s*[-*]\s+(.*)/)?.1 {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: "•")
                            Text(Self.words(item))
                        }
                    } else {
                        Text(Self.words(line))
                    }
                }
            }
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        .environment(\.openURL, OpenURLAction { link in
            Outside.open(link)
            return .handled
        })
    }

    private static func words(_ line: Substring) -> AttributedString {
        (try? AttributedString(markdown: String(line))) ?? AttributedString(line)
    }
}
