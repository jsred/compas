import Foundation
import MediaPlayer

// Soloist produce el audio en otro proceso. Compás publica la sesión que controla.
@MainActor final class MediaControls {
    enum Action {
        case play, pause, toggle, previous, next
    }

    private weak var player: Player?
    private var targets: [(MPRemoteCommand, Any)] = []
    private(set) var registered = false

    init(player: Player) { self.player = player }

    func update() {
        guard let player, player.logged, player.song.active, !player.song.name.isEmpty else {
            stop()
            return
        }
        if !registered {
            let commands = MPRemoteCommandCenter.shared()
            register(commands.playCommand, .play)
            register(commands.pauseCommand, .pause)
            register(commands.togglePlayPauseCommand, .toggle)
            register(commands.previousTrackCommand, .previous)
            register(commands.nextTrackCommand, .next)
            registered = true
        }
        let song = player.song
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.name,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: song.playing ? 1.0 : 0.0
        ]
        if let duration = song.duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let position = song.position { info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position }
        center.nowPlayingInfo = info
        let state: MPNowPlayingPlaybackState = song.playing ? .playing : .paused
        if center.playbackState != state { center.playbackState = state }
    }

    private func register(_ command: MPRemoteCommand, _ action: Action) {
        command.isEnabled = true
        targets.append((command, command.addTarget(handler: handler(for: action))))
    }

    func handler(for action: Action) -> (MPRemoteCommandEvent?) -> MPRemoteCommandHandlerStatus {
        { [weak self] _ in
            // Los eventos del WebSocket y el estado de Player se procesan en la cola principal.
            if Thread.isMainThread {
                return MainActor.assumeIsolated { self?.handle(action) ?? .noActionableNowPlayingItem }
            }
            return DispatchQueue.main.sync { self?.handle(action) ?? .noActionableNowPlayingItem }
        }
    }

    func handle(_ action: Action) -> MPRemoteCommandHandlerStatus {
        guard registered, let player, player.logged, player.song.active, player.ws != nil else {
            return .noActionableNowPlayingItem
        }
        switch action {
        case .play: player.send("play")
        case .pause: player.send("pause")
        case .toggle: player.send(player.song.playing ? "pause" : "play")
        case .previous: player.send("skip_prev")
        case .next: player.send("skip_next")
        }
        return .success
    }

    func stop() {
        guard registered else { return }
        registered = false
        for (command, target) in targets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        targets.removeAll()
        let center = MPNowPlayingInfoCenter.default()
        center.playbackState = .stopped
        center.nowPlayingInfo = nil
    }
}
