import AVFoundation

/// Plays the sounds of a video. It works on a queue of its own: when the Mac's sound output does not start, macOS keeps
/// everyone waiting who talks to a player, and only the sound may be missing then.
final class SoundPlayer: Sendable {
    private let player = AVPlayer()
    private let queue = DispatchQueue(label: "com.irixsoft.nitrate.sound", qos: .userInitiated)

    init(muted: Bool) {
        // Otherwise it does not start at a given time.
        player.automaticallyWaitsToMinimizeStalling = false
        player.isMuted = muted
    }

    /// The mix has to be kept as long as it is played.
    @MainActor func take(_ mix: SoundMix?) {
        let item = mix.map { AVPlayerItem(asset: $0.composition) }
        item?.audioMix = mix?.mix
        queue.async { [player] in player.replaceCurrentItem(with: item) }
    }

    /// Changes how loud the sounds of the present mix are. It plays on.
    @MainActor func takeVolumes(of mix: SoundMix) {
        nonisolated(unsafe) let volumes = mix.mix
        // Swift lets only the main thread set it directly.
        queue.async { [player] in player.currentItem?.setValue(volumes, forKey: "audioMix") }
    }

    /// Goes to a moment, so that it can start there without delay.
    func prepare(at t: Double) async {
        while await isOpening(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        await withCheckedContinuation { done in
            queue.async { [player] in
                guard player.currentItem?.status == .readyToPlay else { return done.resume() }
                player.seek(to: CMTime(t), toleranceBefore: .zero, toleranceAfter: .zero) { _ in done.resume() }
            }
        }
    }

    /// Is at the moment `t` when the clock of the Mac shows `clock`.
    func start(at t: Double, when clock: CMTime) {
        queue.async { [player] in
            guard player.currentItem?.status == .readyToPlay else { return }
            player.setRate(1, time: CMTime(t), atHostTime: clock)
        }
    }

    func stop() {
        queue.async { [player] in player.pause() }
    }

    private func isOpening() async -> Bool {
        await withCheckedContinuation { answer in
            queue.async { [player] in answer.resume(returning: player.currentItem?.status == .unknown) }
        }
    }
}
