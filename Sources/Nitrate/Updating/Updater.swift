import AppKit

/// Looks for a newer release when the user asks, and puts it in the place of this app.
@MainActor @Observable
final class Updater {
    enum State: Equatable {
        case checking
        case newest
        case notChecked(String)
        case available(Release)
    }

    enum Step: Equatable {
        case downloading(Double)
        case unpacking
        case verifying
        case installing
    }

    private(set) var state = State.checking
    /// How far the update is, while it runs.
    private(set) var step: Step?
    /// Why it did not update.
    private(set) var problem: String?
    let version: Version

    /// Called right before the app is replaced. Gives false when the user wants to stay after all.
    @ObservationIgnored var mayReplace: () async throws -> Bool = { true }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let releases: Releases
    @ObservationIgnored private let app: URL
    @ObservationIgnored private let openAfterEnd: @MainActor (URL) throws -> Process
    @ObservationIgnored private let quit: @MainActor () -> Void

    init(
        places: Places, app: URL = Bundle.main.bundleURL,
        openAfterEnd: @escaping @MainActor (URL) throws -> Process = NewApp.openAfterEnd,
        quit: @escaping @MainActor () -> Void = Updater.quit
    ) {
        releases = Releases(address: places.github)
        version = Version(of: app) ?? Version("0.0.0")!
        self.app = app
        self.openAfterEnd = openAfterEnd
        self.quit = quit
    }

    /// From here on nothing stops the update.
    var isInstalling: Bool { step == .installing }

    /// Asks GitHub, unless an update is running.
    func check() {
        guard step == nil else { return }
        stop()
        task = Task {
            let found: State
            do {
                let newest = try await releases.newest()
                found = newest.flatMap { $0.version > version ? .available($0) : nil } ?? .newest
            } catch {
                found = .notChecked(error.localizedDescription)
            }
            if !Task.isCancelled { state = found }
        }
    }

    /// Gives up what is running and removes what was loaded.
    func stop() {
        task?.cancel()
        (task, state, step, problem) = (nil, .checking, nil, nil)
    }

    func update() {
        guard case .available(let release) = state, step == nil else { return }
        problem = nil
        guard NewApp.canReplace(app) else {
            return problem = "Move Nitrate to the Applications folder and open it there to update."
        }
        step = .downloading(0)
        task = Task {
            do {
                try await install(release)
                quit()
            } catch {
                if Task.isCancelled { return }
                step = nil
                if error is CancellationError { return }
                problem = "Couldn’t update Nitrate. You can keep using your current version. \(error.localizedDescription)"
            }
        }
    }

    private func install(_ release: Release) async throws {
        guard let zip = release.zip else { throw NewApp.Problem.missing(release.version) }
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Nitrate.zip")
        do {
            try await releases.download(zip, to: file) { [weak self] share in
                Task { @MainActor in self?.show(share) }
            }
        } catch {
            try Task.checkCancellation()
            throw NewApp.Problem.notDownloaded(error.localizedDescription)
        }
        try go(to: .unpacking)
        let new = try await NewApp.unpack(file, into: folder)
        try go(to: .verifying)
        try await NewApp.check(new, is: release.version, signedLike: app)
        try Task.checkCancellation()
        guard try await mayReplace() else { throw CancellationError() }
        try go(to: .installing)
        let opening: Process
        do { opening = try openAfterEnd(app) } catch { throw NewApp.Problem.notReopened(error.localizedDescription) }
        do {
            // The old one can have the mark of its download, for which macOS would ask about the new one again.
            _ = try FileManager.default.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly)
        } catch {
            opening.terminate()
            throw NewApp.Problem.notReplaced(error.localizedDescription)
        }
    }

    /// Shows the progress of the download in whole percents.
    private func show(_ share: Double) {
        let share = (share * 100).rounded(.down) / 100
        if case .downloading(let before) = step, before < share { step = .downloading(share) }
    }

    private func go(to next: Step) throws {
        try Task.checkCancellation()
        step = next
    }

    private static func quit() {
        // An open sheet or question would keep the app from ending.
        for window in NSApp.windows { window.preventsApplicationTerminationWhenModal = false }
        NSApp.terminate(nil)
    }
}
