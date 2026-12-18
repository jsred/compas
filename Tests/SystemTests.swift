import AppKit
import AuthenticationServices
import Carbon.HIToolbox
import CoreAudio
import MediaPlayer
import Sparkle

final class StubLogin: ASWebAuthenticationSession {
    override func start() -> Bool { false }
}
final class StubWindow: NSWindow {
    override func makeKeyAndOrderFront(_ sender: Any?) {}
}
final class StubAlert: NSAlert {
    override func runModal() -> NSApplication.ModalResponse { .alertFirstButtonReturn }
    override func beginSheetModal(
        for window: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil
    ) {}
}
final class SystemSpy: ApplicationActions, WorkspaceActions, UpdatePresenter {
    var runs = 0
    var activated = false
    var terminated = false
    var link: URL?
    var launched: URL?
    var arguments: [String] = []
    var started = false
    var checks = 0
    func run() { runs += 1 }
    func activate(ignoringOtherApps flag: Bool) { activated = flag }
    func terminate(_ sender: Any?) { terminated = true }
    func open(_ url: URL) -> Bool {
        link = url
        return true
    }
    func urlForApplication(withBundleIdentifier identifier: String) -> URL? {
        precondition(identifier == desktopID)
        return home
    }
    func openApplication(
        at url: URL, configuration: NSWorkspace.OpenConfiguration,
        completionHandler: (@Sendable (NSRunningApplication?, Error?) -> Void)?
    ) {
        launched = url
        arguments = configuration.arguments
    }
    func startUpdater() { started = true }
    func checkForUpdates(_ sender: Any?) {
        precondition(started)
        checks += 1
    }
}
let systemSpy = SystemSpy()

@MainActor func systemTests() async throws {
    Compas.main()
    LauncherEntry.main()
    NSApp.delegate = nil
    precondition(systemSpy.runs == 2)
    fakeLogin.status = .requiresApproval
    precondition(Compas.command(["--enable-media-launch"]) == 1)
    fakeLogin.status = .notRegistered
    precondition(Compas.command(["--enable-media-launch"]) == 0)
    precondition(Compas.command(["--import-key"], input: .nullDevice) == 1)
    fakeLogin.failing = true
    precondition(Compas.command(["--unregister-media-launch"]) == 1)
    fakeLogin.failing = false
    precondition(Compas.command(["--unregister-media-launch"]) == 0)
    precondition(Vault.read() == nil)
    let pipe = Pipe()
    pipe.fileHandleForWriting.write(Data("test-key\n".utf8))
    try pipe.fileHandleForWriting.close()
    precondition(Compas.command(["--import-key"], input: pipe.fileHandleForReading) == 0)
    precondition(Vault.read() == Data("test-key".utf8))
    precondition(!Vault.store(Data("invalid key".utf8)))

    let app = MenuApp()
    precondition(app.modal(StubAlert())() == .alertFirstButtonReturn)
    app.click(NSButton())(nil)
    var error: NSDictionary?
    let result = app.execute(NSAppleScript(source: "return 2")!)(&error)
    precondition(result.int32Value == 2 && error == nil)
    app.isolateUI()
    app.arguments = ["--show-media-menu"]
    var clicks = 0
    app.click = { _ in { _ in clicks += 1 } }
    MediaLaunch.defaults.set(true, forKey: "restoreMediaLauncher")
    let start = Notification(name: NSApplication.didFinishLaunchingNotification)
    app.applicationDidFinishLaunching(start)
    await eventually("show menu") { clicks == 1 }
    precondition(fakeLogin.status == .enabled && app.hasKey && systemSpy.activated)
    app.menuNeedsUpdate(app.menu)
    precondition(app.menu.items.contains { $0.keyEquivalent == "f" })
    app.publishMediaState()
    app.menuNeedsUpdate(NSMenu())
    app.handle(NSMenuItem())
    app.desktop("next track")
    app.update()
    app.menuWillOpen(app.menu)
    app.showMediaMenu()
    precondition(clicks == 1)
    app.menuDidClose(app.menu)
    app.select("mediaLaunch")
    precondition(fakeLogin.status == .notRegistered)
    fakeLogin.afterRegistration = .requiresApproval
    app.toggleMediaLaunch()
    app.menuNeedsUpdate(app.menu)
    app.toggleMediaLaunch()
    precondition(FakeLogin.settingsOpened == 2)
    fakeLogin.status = .notRegistered
    fakeLogin.afterRegistration = .enabled
    fakeLogin.failing = true
    app.toggleMediaLaunch()
    fakeLogin.failing = false
    var presented = false
    app.search.present = { _ in { _ in presented = true } }
    var event: EventRef?
    CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
    defer { ReleaseEvent(event) }
    var id = EventHotKeyID(signature: 0x436D_7073, id: 1)
    let context = Unmanaged.passUnretained(app.shortcut!).toOpaque()
    precondition(SearchShortcut.handleEvent(nil, nil, nil) == OSStatus(eventNotHandledErr))
    precondition(SearchShortcut.handleEvent(nil, event, context) == OSStatus(eventNotHandledErr))
    SetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        MemoryLayout.size(ofValue: id), &id)
    precondition(SearchShortcut.handleEvent(nil, event, context) == noErr && presented)
    let register = SearchShortcut.register
    SearchShortcut.register = { _, _, _, _, _, _ in OSStatus(eventHotKeyExistsErr) }
    precondition(SearchShortcut(keyCode: app.shortcutKey) {} == nil)
    SearchShortcut.register = register
    app.shortcut = nil
    app.select("open")
    precondition(systemSpy.launched == home)
    app.select("dashboard")
    precondition(systemSpy.link?.path == "/dashboard/soloist")
    Vault.remove(account: "Spotify Soloist")
    app.select("restart")
    app.modal = { _ in { .alertFirstButtonReturn } }
    app.setup()
    precondition(Vault.read() == nil)
    app.modal = { alert in
        {
            (alert.accessoryView as? NSSecureTextField)?.stringValue = "new-key"
            return .alertFirstButtonReturn
        }
    }
    app.select("key")
    precondition(Vault.read() == Data("new-key".utf8))
    app.select("restart")
    app.motorURL = home
    for path in ["/usr/bin/true", "/usr/bin/false", "/missing"] {
        app.makeProcess = { _, _ in tool(path) }
        app.select("update")
        app.menuNeedsUpdate(app.menu)
        await eventually("motor update") { !app.updating }
    }
    app.music(start)
    app.desktopApps = { _ in [.current] }
    app.makeProcess = { _, _ in tool("/missing") }
    app.loadDesktopMetadata()
    precondition(app.desktopRequest == nil)
    app.makeProcess = { _, _ in tool("/usr/bin/true") }
    app.loadDesktopMetadata()
    await eventually("missing metadata") { app.desktopRequest == nil }
    app.makeProcess = { _, _ in tool("/bin/sleep", ["10"]) }
    app.loadDesktopMetadata()
    let cancelled = app.desktopRequest!
    app.music(start)
    await eventually("cancelled metadata") { !cancelled.isRunning }
    let trackID = "1234567890abcdefghijkl"
    let track = "spotify:track:" + trackID
    let station = "spotify:station:track:" + trackID
    app.makeProcess = { _, _ in
        tool("/usr/bin/printf", ["\(track)\\nplaying\\nhttps://i.scdn.co/image/test\\nTitle\\nBand"])
    }
    app.menuNeedsUpdate(app.menu)
    precondition(app.radioItem?.isHidden == true)
    await eventually("desktop cover") { app.desktopRequest == nil }
    precondition(app.desktopSong.name == "Title" && app.desktopSong.playing && app.desktopSong.cover != nil)
    precondition(app.desktopSong.radioURI == station && app.radioItem?.isHidden == false)
    app.music(
        Notification(
            name: start.name, userInfo: ["Name": "Track", "Artist": "Singer", "Player State": "Playing"]))
    precondition(app.desktopSong.artist == "Singer" && app.desktopSong.playing)
    await eventually("refresh cover") { app.desktopRequest == nil }
    app.execute = { _ in
        { error in
            error?.pointee = ["failure": true]
            return NSAppleEventDescriptor.null()
        }
    }
    app.desktop("playpause")
    var actions: [String] = []
    app.execute = { script in
        { _ in
            actions.append(script.source!)
            return NSAppleEventDescriptor.null()
        }
    }
    let desktopHeader = app.nowPlaying!
    for (button, action) in [(desktopHeader.playPause, "playpause"), (desktopHeader.previous, "previous track"),
                             (desktopHeader.next, "next track")] {
        button.performClick(nil)
        precondition(actions.last?.hasSuffix(action) == true)
    }
    app.select("deskvol-40")
    app.makeProcess = { _, _ in
        tool(
            "/usr/bin/printf", ["\(track)\\nplaying\\nhttps://i.scdn.co/image/test\\nTitle\\nBand\\ntrue\\ntrue"])
    }
    desktopHeader.shuffle.performClick(nil)
    await eventually("desktop shuffle") { app.desktopRequest == nil }
    precondition(actions.last?.contains("set shuffling") == true && desktopHeader.shuffle.state == .on)
    precondition(desktopHeader.repeatButton.title == "Repetir todo")
    app.makeProcess = { _, _ in
        tool(
            "/usr/bin/printf", ["\(track)\\nplaying\\nhttps://i.scdn.co/image/test\\nTitle\\nBand\\ntrue\\nfalse"]
        )
    }
    desktopHeader.repeatButton.performClick(nil)
    await eventually("desktop repeat") { app.desktopRequest == nil }
    precondition(actions.last?.contains("set repeating") == true && desktopHeader.repeatButton.state == .off)
    actions.removeLast(2)
    let uri = "spotify:playlist:1234567890abcdefghijkl"
    app.playPlaylist(Playlist(link: uri, name: "List")!)
    precondition(actions.count == 5 && actions.last!.contains(uri))
    let radio = app.radioItem!
    func notifyTrack(_ id: String) {
        app.music(
            Notification(
                name: start.name,
                userInfo: [
                    "Track ID": id, "Name": "New song", "Artwork URL": "https://i.scdn.co/image/test",
                ]))
    }
    notifyTrack("spotify:episode:" + trackID)
    precondition(radio.isHidden && app.desktopRequest == nil)
    notifyTrack(track + "\" & foo")
    app.select("songRadio")
    precondition(radio.isHidden && actions.count == 5)
    notifyTrack(track)
    precondition(!radio.isHidden && !app.desktopSong.playing)
    precondition(!radio.isEnabled && radio.toolTip?.contains("Soloist") == true)
    app.select("songRadio")
    precondition(actions.count == 5)
    let player = app.player
    let socket = FakeSocket()
    player.ws = socket
    player.event(["type": "auth_state", "logged_in": true])
    precondition(!app.local && radio.isEnabled && radio.toolTip == nil)
    app.menu.performActionForItem(at: app.menu.index(of: radio))
    precondition(socket.command["command"] as? String == "play" && socket.command["uri"] as? String == station)
    precondition(actions.count == 5)
    precondition(!radio.isEnabled && radio.title == "Iniciando radio…")
    player.event(["type": "playback_state", "status": "playing", "context": ["uri": station]])
    precondition(radio.isEnabled && !player.startingRadio)
    app.menuNeedsUpdate(app.menu)
    precondition(app.menu.items.contains { $0.title == "Escuchar en esta Mac" })
    player.event(["type": "playback_state", "item": JSON()])
    player.event([
        "type": "playback_state", "is_active": true, "status": "playing",
        "context": ["uri": uri, "decorations": ["identity": ["name": "Test"]]],
        "position": ["position_ms": 1500.0],
        "item": ["decorations": ["identity": ["name": "Test"], "playback": ["duration_ms": 3000.0]]],
    ])
    precondition(player.song.duration == 3 && player.song.position == 1.5)
    precondition(app.library.recent.first?.uri == uri && app.mediaControls.registered)
    app.menuNeedsUpdate(app.menu)
    let localRadio = app.radioItem!
    precondition(localRadio.isHidden)
    let otherID = "abcdefghijkl1234567890"
    player.event([
        "type": "playback_state", "status": "paused", "is_active": true,
        "item": ["uri": "spotify:track:" + otherID, "decorations": ["identity": ["name": "Other"]]],
    ])
    precondition(!localRadio.isHidden && localRadio.title == "Iniciar radio de la canción")
    app.menu.performActionForItem(at: app.menu.index(of: localRadio))
    precondition(socket.command["command"] as? String == "play")
    precondition(socket.command["uri"] as? String == "spotify:station:track:" + otherID)
    precondition(actions.count == 5)
    let loading = MenuApp()
    loading.isolateUI()
    loading.player.logged = true
    loading.player.ws = FakeSocket()
    loading.player.startRadio(from: player.song)
    loading.menuNeedsUpdate(loading.menu)
    precondition(loading.menu.items.first?.title == "Iniciando radio…")
    loading.player.unplug()
    precondition(!loading.player.startingRadio)
    var cleared = player.song
    cleared.apply(["type": "playback_state"])
    precondition(cleared.radioURI == nil)
    print("Song radio, desktop fallback and playback changes OK")
    app.nowPlaying!.shuffle.performClick(nil)
    precondition(socket.command["enabled"] as? Bool == true)
    app.select("vol-50")
    app.select("vol-101")
    app.select("")
    precondition(socket.command["volume"] as? Int == 50)
    let next = app.mediaControls.handler(for: .next)
    let status = await Task.detached { next(nil) }.value
    precondition(status == .success && socket.command["command"] as? String == "skip_next")
    precondition(next(nil) == .success)
    let stale = MediaControls(player: player).handler(for: .play)
    let unavailable = await Task.detached { stale(nil) }.value
    precondition(unavailable == .noActionableNowPlayingItem && stale(nil) == .noActionableNowPlayingItem)
    try await modeTests(app, socket)
    try await updateTests(app)
    app.select("quit")
    precondition(systemSpy.terminated)
    app.applicationWillTerminate(start)
    precondition(player.ws == nil && !player.closing)
    MediaLaunch.notifications.removeObserver(app)
    try await launcherTests(start)
    print("App lifecycle, desktop controls, shortcut, updates and launcher OK")
}

@MainActor func updateTests(_ app: MenuApp) async throws {
    let updates = app.appUpdates
    let updater = (updates.controller as! SPUStandardUpdaterController).updater
    updates.controller = systemSpy
    updates.session = FakeHTTP.session()
    updates.feed = nil
    app.select("checkUpdates")
    precondition(!updates.checking)
    updates.feed = "https://example.org/appcast.xml"
    FakeHTTP.reply = { _ in (200, Data()) }
    var abandoned: MenuApp? = MenuApp()
    abandoned!.appUpdates.feed = updates.feed
    abandoned!.appUpdates.session = updates.session
    abandoned!.select("checkUpdates")
    abandoned = nil
    for code in [404, 0, 200] {
        FakeHTTP.reply = { request in
            precondition(request.httpMethod == "HEAD")
            return (code, Data())
        }
        app.select("checkUpdates")
        app.select("checkUpdates")
        precondition(updates.checking)
        app.menuNeedsUpdate(app.menu)
        await eventually("version check") { !updates.checking }
    }
    precondition(systemSpy.checks == 1)
    let item = SUAppcastItem(dictionary: [
        "enclosure": [
            "url": "https://example.org/app.zip",
            "sparkle:version": "2", "sparkle:shortVersionString": "1.1",
        ]
    ])!
    updates.updater(updater, didFindValidUpdate: item)
    app.menuNeedsUpdate(app.menu)
    let options = app.menu.items.first { $0.title == "Opciones" }!.submenu!
    precondition(options.items.contains { $0.title == "Actualizar a Compás 1.1…" })
    app.updating = true
    app.menuNeedsUpdate(app.menu)
    app.updating = false
    updates.updaterDidNotFindUpdate(updater, error: failure)
    precondition(updates.available == nil)
    fakeLogin.status = .enabled
    fakeLogin.failing = true
    updates.updaterWillRelaunchApplication(updater)
    precondition(!MediaLaunch.defaults.bool(forKey: "restoreMediaLauncher"))
    fakeLogin.failing = false
    updates.updaterWillRelaunchApplication(updater)
    precondition(updates.relaunching && MediaLaunch.defaults.bool(forKey: "restoreMediaLauncher"))
}

@MainActor func launcherTests(_ start: Notification) async throws {
    let launcher = Launcher()
    precondition(launcher.applications(MediaLaunch.appID).isEmpty)
    launcher.getProperty = { _, _, _, _, _, _ in -1 }
    launcher.applicationDidFinishLaunching(start)
    launcher.closed(start)
    let other = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier != nil }!
    let identifier = MediaLaunch.appID
    MediaLaunch.appID = other.bundleIdentifier!
    launcher.closed(Notification(name: start.name, userInfo: [NSWorkspace.applicationUserInfoKey: other]))
    MediaLaunch.appID = identifier
    try await Task.sleep(nanoseconds: 700_000_000)
    launcher.getProperty = { _, property, _, _, _, value in
        let device = property.pointee.mSelector == kAudioHardwarePropertyDefaultOutputDevice
        value.storeBytes(of: UInt32(device ? 98765 : 0), as: UInt32.self)
        return noErr
    }
    var address = AudioObjectPropertyAddress()
    launcher.deviceChanged(1, &address)
    launcher.deviceChanged(1, &address)
    launcher.audioChanged(1, &address)
    var queried = false
    launcher.applications = { _ in
        queried = true
        return [.current]
    }
    let idle = Notification(name: MediaLaunch.state, object: "idle")
    launcher.playerChanged(idle)
    await eventually("media state query") { queried }
    let quiet = launcher.getProperty
    launcher.getProperty = { _, _, _, _, _, _ in -1 }
    launcher.playerChanged(idle)
    launcher.getProperty = quiet
    launcher.applications = { _ in [] }
    launcher.audioChanged(1, &address)
    let center = MPNowPlayingInfoCenter.default()
    await eventually("ready") { center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Abrir Compás" }
    launcher.playerChanged(idle)
    launcher.deviceChanged(1, &address)
    launcher.audioChanged(1, &address)
    launcher.applications = { _ in
        queried = true
        return [.current]
    }
    await eventually("armed") { center.playbackState == .paused }
    queried = false
    precondition(launcher.handleCommand(nil) == .success)
    await eventually("existing app") { queried }
    let unbundled = Launcher()
    unbundled.openMenu()
    let cold = Launcher()
    let parent = home.appendingPathComponent("Compas.app")
    try fm.createDirectory(at: parent.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": MediaLaunch.appID, "CFBundlePackageType": "APPL"]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: parent.appendingPathComponent("Contents/Info.plist"))
    cold.bundleURL = parent.appendingPathComponent("Contents/Library/LoginItems/Helper.app")
    cold.openMenu()
    precondition(systemSpy.launched?.path == parent.path && systemSpy.arguments == ["--show-media-menu"])
    systemSpy.launched = nil
    cold.openMenu()
    precondition(systemSpy.launched == nil)
    center.playbackState = .stopped
    center.nowPlayingInfo = nil
}

@MainActor func modeTests(_ app: MenuApp, _ socket: FakeSocket) async throws {
    let player = app.player
    let header = app.nowPlaying!
    player.event(["type": "options_changed", "options": ["shuffle": true, "repeat": "off"]])
    precondition(header.shuffle.state == .on && header.repeatButton.state == .off)
    header.shuffle.performClick(nil)
    precondition(
        socket.command["command"] as? String == "set_shuffle" && socket.command["enabled"] as? Bool == false)
    for (mode, first, second, enabled, label) in [
        ("context", "set_repeat_track", "set_repeat_context", true, "Repetir todo"),
        ("track", "set_repeat_context", "set_repeat_track", true, "Repetir una"),
        ("off", "set_repeat_track", "set_repeat_context", false, "Repetir"),
    ] {
        header.repeatButton.performClick(nil)
        let pair = Array(socket.commands.suffix(2))
        precondition(pair[0]["command"] as? String == first && pair[0]["enabled"] as? Bool == false)
        precondition(pair[1]["command"] as? String == second && pair[1]["enabled"] as? Bool == enabled)
        player.event(["type": "options_changed", "options": ["repeat": mode]])
        precondition(header.repeatButton.title == label)
    }

    let id = "1234567890abcdefghijkl"
    let artist = "abcdefghijkl1234567890"
    let seed: JSON = [
        "uri": "spotify:track:" + id,
        "decorations": [
            "identity": ["name": "Song"], "creators": [["entity": ["uri": "spotify:artist:" + artist]]],
        ],
    ]
    let test = Player()
    let connection = FakeSocket()
    test.logged = true
    test.ws = connection
    test.event(["type": "playback_state", "item": seed, "status": "playing"])
    let source = test.song
    test.startRadio(from: source)
    let idle: JSON = ["type": "playback_state", "status": "idle"]
    test.event(idle)
    precondition(test.song.artistURI == nil)
    let station = "spotify:station:artist:" + artist
    await eventually("artist radio after empty track radio") { connection.command["uri"] as? String == station }
    test.event([
        "type": "playback_state", "context": ["uri": station], "status": "playing",
        "available_actions": ["pause": JSON()], "item": seed,
    ])
    precondition(!test.startingRadio)
    header.update(test.song)
    precondition(header.status.stringValue == "Radio del artista")
    precondition(!header.shuffle.isEnabled && !header.repeatButton.isEnabled)
    test.event([
        "type": "playback_state", "context": ["uri": source.radioURI!], "status": "paused",
        "available_actions": ["shuffle": JSON(), "set_repeat": JSON()], "item": seed,
    ])
    header.update(test.song)
    precondition(header.status.stringValue == "Radio de la canción · En pausa")
    precondition(header.shuffle.isEnabled && header.repeatButton.isEnabled)
    test.startRadio(from: source)
    test.event(idle)
    await eventually("recheck before fallback") { connection.command["command"] as? String == "get_state" }
    test.send("pause")
    try await Task.sleep(nanoseconds: 800_000_000)
    precondition(!test.startingRadio && connection.command["command"] as? String == "pause")
    test.startRadio(from: source)
    test.event(idle)
    await eventually("unavailable stations replay original track") {
        connection.command["uri"] as? String == source.trackURI
    }
    precondition(!test.startingRadio && test.message.contains("Radio no disponible"))
    print("Shuffle, repeat modes, radio fallback and cancellation OK")
}
