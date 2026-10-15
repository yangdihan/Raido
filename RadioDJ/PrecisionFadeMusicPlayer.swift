import Foundation
import MediaPlayer

@MainActor
final class PrecisionFadeMusicPlayer {
    private let player = MPMusicPlayerController.applicationMusicPlayer
    private(set) var songs: [SongSummary] = []
    private var unduckedVolume: Float?
    private var fadeGeneration = 0

    // The SDK marks MPMusicPlayerController.volume unavailable. This KVC bridge
    // exists only for on-device experiments and is not the production path.
    private var volume: Float {
        get {
            (player.value(forKey: "volume") as? NSNumber)?.floatValue ?? 1
        }
        set {
            player.setValue(newValue, forKey: "volume")
        }
    }

    var status: String {
        switch player.playbackState {
        case .playing:
            "Playing"
        case .paused:
            "Paused"
        case .stopped:
            "Stopped"
        case .interrupted:
            "Interrupted"
        case .seekingForward:
            "Seeking forward"
        case .seekingBackward:
            "Seeking backward"
        @unknown default:
            "Unknown"
        }
    }

    var currentIndex: Int? {
        let index = player.indexOfNowPlayingItem
        return index == NSNotFound || !songs.indices.contains(index) ? nil : index
    }

    var playbackTime: TimeInterval {
        player.currentPlaybackTime.isFinite ? player.currentPlaybackTime : 0
    }

    func prepare(songs newSongs: [SongSummary], startingAt: SongSummary?) async throws {
        let storeIDs = newSongs.map(\.playbackStoreID).filter { !$0.isEmpty && !$0.hasPrefix("i.") }
        guard storeIDs.count == newSongs.count else {
            throw PrecisionFadeError.missingStoreID
        }

        restoreVolumeImmediately()
        songs = newSongs
        player.stop()
        player.repeatMode = .none
        player.shuffleMode = .off
        player.setQueue(with: storeIDs)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            player.prepareToPlay { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }

        if let startingAt = startingAt,
           let index = newSongs.firstIndex(of: startingAt) {
            for _ in 0..<index {
                player.skipToNextItem()
            }
        }
    }

    func play() {
        player.play()
    }

    func pause() {
        player.pause()
    }

    func stop() {
        restoreVolumeImmediately()
        player.stop()
        songs = []
    }

    func skipToNext() {
        player.skipToNextItem()
    }

    func skipToPrevious() {
        player.skipToPreviousItem()
    }

    func duckMusic(to fractionOfOriginalVolume: Float = 0.35, duration: TimeInterval = 0.65) async {
        if unduckedVolume == nil {
            unduckedVolume = volume
        }

        guard let unduckedVolume else {
            return
        }
        let fraction = min(max(fractionOfOriginalVolume, 0), 1)
        _ = await fade(to: unduckedVolume * fraction, duration: duration)
    }

    func restoreMusicVolume(duration: TimeInterval = 1.25) async {
        guard let unduckedVolume else {
            return
        }

        if await fade(to: unduckedVolume, duration: duration) {
            self.unduckedVolume = nil
        }
    }

    func restoreVolumeImmediately() {
        fadeGeneration += 1
        if let unduckedVolume {
            volume = unduckedVolume
            self.unduckedVolume = nil
        }
    }

    @discardableResult
    private func fade(to targetVolume: Float, duration: TimeInterval) async -> Bool {
        fadeGeneration += 1
        let generation = fadeGeneration
        let startVolume = volume
        let steps = max(1, Int(duration * 20))

        for step in 1...steps {
            guard !Task.isCancelled, generation == fadeGeneration else {
                return false
            }

            let linearProgress = Float(step) / Float(steps)
            let easedProgress = linearProgress * linearProgress * (3 - (2 * linearProgress))
            volume = startVolume + (targetVolume - startVolume) * easedProgress

            do {
                try await Task.sleep(nanoseconds: 50_000_000)
            } catch {
                return false
            }
        }

        return generation == fadeGeneration
    }
}

private enum PrecisionFadeError: LocalizedError {
    case missingStoreID

    var errorDescription: String? {
        "This playlist does not expose catalog store IDs required by the precision fade player."
    }
}
