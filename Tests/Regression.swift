import AppKit
import MediaPlayer

@MainActor func regressionTests() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let controller = MenuApp()
    precondition(controller.desktopApps(MediaLaunch.appID).isEmpty)
    controller.isolateUI()
    let player = controller.player
    let socket = FakeSocket()
    player.ws = socket
    func entries() -> [String] {
        controller.menuNeedsUpdate(controller.menu)
        return controller.menu.items.map { $0.title }
    }
    precondition(entries().contains("Conectar Soloist…"))
    let options = controller.menu.items.first { $0.title == "Opciones" }!.submenu!
    precondition(options.items.filter { $0.representedObject as? String == "checkUpdates" }.count == 1)
    precondition(options.items.contains { $0.title == "Buscar actualizaciones…" && $0.isEnabled })
    precondition(!controller.appUpdates.checking && controller.appUpdates.available == nil)
    let settings = NSDictionary(contentsOfFile: "Info.plist")!
    precondition(settings["SUEnableAutomaticChecks"] as? Bool == true)
    precondition(settings["SUScheduledCheckInterval"] as? Int == 604800)
    for key in ["SUAutomaticallyUpdate", "SUAllowsAutomaticUpdates"] {
        precondition(settings[key] as? Bool == false)
    }
    for key in ["SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction", "SURequireFeedBundleIdentifier"] {
        precondition(settings[key] as? Bool == true)
    }
    print("Búsqueda semanal, instalación manual y verificación de firmas OK")
    player.event(["type": "auth_state", "logged_in": true, "is_active": true])
    _ = entries()
    precondition(controller.nowPlaying?.playPause.title == "Reproducir")
    precondition(controller.nowPlaying?.volume.integerValue == player.song.volume)
    controller.nowPlaying!.playPause.performClick(nil)
    precondition(socket.command["command"] as? String == "play")
    player.event([
        "type": "playback_state", "status": "playing", "volume": 60, "is_active": true,
        "item": [
            "decorations": [
                "identity": ["name": "Prueba"],
                "creators": [["entity": ["decorations": ["identity": ["name": "Artista"]]]]],
            ]
        ],
    ])
    let controls = entries()
    let header = controller.menu.items.first?.view as! NowPlayingView
    header.layoutSubtreeIfNeeded()
    let buttons = [header.shuffle, header.previous, header.playPause, header.next, header.repeatButton]
    precondition(buttons.allSatisfy { $0.imagePosition == .imageOnly && $0.image != nil && $0.target === controller })
    precondition(header.playPause.frame.midX == header.bounds.midX)
    precondition(header.playPause.title == "Pausar" && header.playPause.accessibilityLabel() == "Pausar")
    for (button, action) in [(header.playPause, "pause"), (header.next, "skip_next"), (header.previous, "skip_prev")] {
        button.performClick(nil)
        precondition(socket.command["command"] as? String == action)
    }
    let media = controller.mediaControls
    precondition(media.handle(.toggle) == .noActionableNowPlayingItem)

    player.ws = socket
    media.update()
    media.update()
    precondition(media.registered)
    let center = MPNowPlayingInfoCenter.default()
    precondition(center.playbackState == .playing)
    precondition(center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Prueba")
    for (action, expected) in [
        (MediaControls.Action.toggle, "pause"), (.previous, "skip_prev"), (.next, "skip_next"), (.pause, "pause"),
        (.play, "play"),
    ] {
        precondition(media.handle(action) == .success)
        precondition(socket.command["command"] as? String == expected)
    }
    player.song.playing = false
    media.update()
    precondition(center.playbackState == .paused && media.handle(.toggle) == .success)
    precondition(socket.command["command"] as? String == "play")
    player.song.active = false
    media.update()
    precondition(!media.registered && media.handle(.next) == .noActionableNowPlayingItem)
    precondition(center.nowPlayingInfo == nil || center.nowPlayingInfo?.isEmpty == true)
    player.ws?.cancel(with: .goingAway, reason: nil)
    player.ws = socket
    player.song.active = true
    player.song.playing = true
    print("Controles del menú, comandos multimedia, pausa, reanudación y liberación de la sesión OK")
    precondition(header.title.stringValue == "Prueba" && header.artist.stringValue == "Artista")
    precondition(header.status.stringValue == "Reproduciendo")
    precondition(controls.allSatisfy { !["Pausar", "Anterior", "Siguiente"].contains($0) })
    precondition(controls.contains("Buscar en Spotify…") && !controls.contains { $0.hasPrefix("Volumen") })
    precondition(header.volume.minValue == 0 && header.volume.maxValue == 100 && header.volume.isContinuous)
    precondition(header.volume.integerValue == 60 && header.percentage.stringValue == "60 %")
    precondition(header.volume.accessibilityLabel() == "Volumen" && header.speaker.title == "Silenciar")
    precondition(header.volume.frame.maxY < header.playPause.frame.minY)
    precondition(header.volume.frame.minX > header.speaker.frame.maxX)
    precondition(header.volume.frame.maxX < header.percentage.frame.minX)
    precondition(header.shuffle.state == .off && header.repeatButton.state == .off)
    player.event([
        "type": "playback_state", "status": "paused", "options": ["shuffle": true],
        "item": ["decorations": ["identity": ["name": "Prueba"]]],
    ])
    controller.updateNowPlaying(player.song)
    precondition(header.playPause.title == "Reproducir" && header.shuffle.state == .on)
    header.playPause.performClick(nil)
    precondition(socket.command["command"] as? String == "play")
    player.event(["type": "auth_state", "logged_in": false])
    precondition(!entries().contains("Prueba"))
    let sample = "1234567890abcdefghijkl"
    let uri = "spotify:playlist:" + sample
    let link = "https://open.spotify.com/intl-es/playlist/" + sample + "?si=omit"
    let p = Playlist(link: link, name: "  Con   espacios ")!
    precondition(p.uri == uri && p.name == "Con espacios")
    for bad in [
        "spotify:album:" + sample, "spotify:playlist:x", "https://open.spotify.com.evil.com/playlist/" + sample,
        "https://open.spotify.com/track/" + sample, uri + "\"",
    ] {
        precondition(Playlist.parse(bad) == nil)
    }
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: tmp) }
    controller.library = PlaylistStore(file: tmp)
    controller.library.observe(p)
    controller.library.observe(p)
    precondition(controller.library.recent.count == 1)
    player.event(["type": "auth_state", "logged_in": true, "is_active": true])
    player.event([
        "type": "playback_state", "status": "paused",
        "context": ["uri": uri, "decorations": ["identity": ["name": p.name]]],
    ])
    func playlists() -> NSMenu {
        _ = entries()
        return controller.menu.items.first { $0.title == "Playlists" }!.submenu!
    }
    let pm = playlists()
    let choice = pm.items.first(where: { $0.title == p.name })!
    precondition(choice.state == .on && choice.isEnabled)
    pm.performActionForItem(at: pm.index(of: choice))
    precondition(socket.command["command"] as? String == "play")
    precondition(socket.command["uri"] as? String == uri)
    precondition(socket.command["type"] as? String == "command")
    print("Selección desde el menú y comando de reproducción con URI correcta OK")
    controller.handle(pm.items.first(where: { $0.representedObject as? String == "saveCurrent" })!)
    precondition(controller.library.recent.isEmpty && PlaylistStore(file: tmp).saved == [p])
    let remove = playlists().items.first(where: { $0.title == "Quitar de Compás" })!.submenu!
    controller.handle(remove.items.first!)
    controller.library.observe(p)
    precondition(PlaylistStore(file: tmp).all.isEmpty)
    controller.library.save(p)
    player.event(["type": "playback_state", "status": "playing", "context": ["uri": "spotify:album:" + sample]])
    precondition(
        player.song.playlist == nil && playlists().items.first(where: { $0.title == p.name })?.state == .off)
    print("Enlaces, validación, persistencia, recientes, selección, guardado y eliminación local OK")
    print("Menú, metadatos, reproducción, pausa, volumen, aleatorio y desconexión OK")
    let imageURL = "https://i.scdn.co/image/abc"
    let covers: [JSON] = [
        ["size": "small", "url": "https://i.scdn.co/image/small"],
        ["size": "default", "url": imageURL],
    ]
    let art: JSON = ["visual_identity": ["cover": covers]]
    var testSong = Song()
    testSong.apply(["item": ["decorations": art]])
    precondition(testSong.cover?.absoluteString == imageURL)
    testSong.apply(["type": "playback_state", "item": NSNull()])
    precondition(testSong.cover == nil)
    precondition(CoverView.soloist(["parent": ["entity": ["decorations": art]]])?.absoluteString == imageURL)
    precondition(CoverView.url("https://i.scdn.co.attacker.example/x") == nil)
    let images = [["url": imageURL]]
    let album: JSON = [
        "name": "Disco", "uri": "spotify:album:" + sample, "images": images, "artists": [["name": "Grupo"]],
    ]
    let track: JSON = [
        "name": "Tema", "uri": "spotify:track:" + sample, "album": album, "artists": [["name": "Grupo"]],
    ]
    let artist: JSON = ["name": "Grupo", "uri": "spotify:artist:" + sample, "images": images]
    let list: JSON = ["name": "Lista", "uri": uri, "owner": ["display_name": "Autor"]]
    let results = SearchHit.parse([
        "tracks": ["items": [track, ["name": "Invalido", "uri": "spotify:track:x"]]],
        "artists": ["items": [artist]], "albums": ["items": [album]],
        "playlists": ["items": [NSNull(), list] as [Any]],
    ])
    precondition(results.map(\.kind) == [.track, .artist, .album, .playlist])
    precondition(results.map(\.detail) == ["Grupo", "", "Grupo", "Autor"])
    precondition(results[0].image?.absoluteString == imageURL)
    precondition(Spotify.searchURL("A+B & C").absoluteString.contains("A%2BB%20%26%20C"))
    precondition(
        Spotify.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    let callback = URL(string: Spotify.redirect + "?code=ok&state=xyz")
    precondition((try? Spotify.callback(callback, state: "xyz")) == "ok")
    precondition((try? Spotify.callback(callback, state: "wrong")) == nil)
    print("Portadas, resultados agrupados, parámetros de búsqueda y autorización PKCE OK")

}
