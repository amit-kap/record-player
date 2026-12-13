import MediaPlayer

/// The Mac's media keys and the Now Playing panel, wired to the turntable.
@MainActor
final class MediaKeys {
    private weak var turntable: TurntableModel?

    func connect(to turntable: TurntableModel) {
        guard self.turntable == nil else { return }
        self.turntable = turntable
        let center = MPRemoteCommandCenter.shared()
        let handle: (@escaping @MainActor (TurntableModel) -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = {
            [weak self] action in
            { [weak self] _ in
                Task { @MainActor in
                    if let turntable = self?.turntable { action(turntable) }
                }
                return .success
            }
        }
        center.togglePlayPauseCommand.addTarget(handler: handle { $0.togglePlay() })
        center.playCommand.addTarget(handler: handle { if !($0.isNeedleDown && $0.isMotorOn), !$0.isCueing { $0.togglePlay() } })
        center.pauseCommand.addTarget(handler: handle { if ($0.isNeedleDown && $0.isMotorOn) || $0.isCueing { $0.togglePlay() } })
        center.nextTrackCommand.addTarget(handler: handle { $0.nextTrack() })
        center.previousTrackCommand.addTarget(handler: handle { $0.previousTrack() })
    }

    func update(from turntable: TurntableModel) {
        let info = MPNowPlayingInfoCenter.default()
        // With a record on the platter the app stays the one the keys go to, also while stopped; with no now
        // playing at all, macOS hands the play key to the Music app.
        let shown = turntable.nowPlaying ?? turntable.record.flatMap { record in
            record.tracks.indices.contains(turntable.currentTrack) ? record.tracks[turntable.currentTrack] : nil
        }
        guard let track = shown else {
            info.nowPlayingInfo = nil
            info.playbackState = .stopped
            return
        }
        info.nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: turntable.record?.title ?? "",
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(turntable.elapsedSeconds),
            MPNowPlayingInfoPropertyPlaybackRate: turntable.isMotorOn ? 1.0 : 0.0,
        ]
        let state: MPNowPlayingPlaybackState = turntable.isMotorOn ? .playing : .paused
        if state == .paused, !hasClaimed {
            // macOS sends the keys to the app that last played; one that never has is skipped, and the play key
            // opens the Music app. Saying "playing" for a moment makes this the app the keys go to.
            hasClaimed = true
            info.playbackState = .playing
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                if MPNowPlayingInfoCenter.default().playbackState == .playing, !turntable.isMotorOn {
                    MPNowPlayingInfoCenter.default().playbackState = .paused
                }
            }
            return
        }
        hasClaimed = true
        info.playbackState = state
    }

    /// The app has been the Now Playing app once.
    private var hasClaimed = false
}
