import Network
import Observation

/// Whether the Mac has a way to the internet, and when those who found none try again.
@MainActor @Observable
final class Online {
    private(set) var isOnline = true
    /// Called when there is internet again, and some time after `tryLater`.
    @ObservationIgnored var tryAgain: [() -> Void] = []
    @ObservationIgnored var pause = Duration.seconds(30)

    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var later: Task<Void, any Error>?

    init() {
        watching = Task { [weak self] in
            for await path in NWPathMonitor() { self?.take(path.status == .satisfied) }
        }
    }

    deinit {
        watching?.cancel()
        later?.cancel()
    }

    /// Has everyone try again after the pause. The Mac can stay on its Wi-Fi while the internet behind it is gone, and then
    /// macOS never says that it is back.
    func tryLater() {
        guard later == nil else { return }
        later = Task { [weak self, pause] in
            try await Task.sleep(for: pause)
            self?.later = nil
            self?.tryAgain.forEach { $0() }
        }
    }

    private func take(_ now: Bool) {
        let isBack = now && !isOnline
        if now != isOnline { isOnline = now }
        if isBack { tryAgain.forEach { $0() } }
    }
}
