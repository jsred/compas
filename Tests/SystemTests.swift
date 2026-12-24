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
    let updater = (app.appUpdates.controller as! SPUStandardUpdaterController).updater
    app.appUpdates.controller = systemSpy
    app.applicationDidFinishLaunching(start)
    precondition(systemSpy.started && systemSpy.checks == 0)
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
    let login = FakeLogin()
    app.loginService = login
    func loginItem() -> NSMenuItem {
        app.menuNeedsUpdate(app.menu)
        let options = app.menu.items.first { $0.title == "Opciones" }!.submenu!
        return options.items.first { $0.representedObject as? String == "openAtLogin" }!
    }
    precondition(loginItem().title == "Abrir al iniciar sesión" && loginItem().state == .off)
    app.handle(loginItem())
    precondition(loginItem().state == .on && fakeLogin.status == .notRegistered)
    app.handle(loginItem())
    precondition(login.status == .notRegistered && loginItem().state == .off)
    login.afterRegistration = .requiresApproval
    app.handle(loginItem())
    precondition(loginItem().title == "Autorizar apertura al iniciar sesión…" && loginItem().state == .off)
    app.handle(loginItem())
    precondition(FakeLogin.settingsOpened == 4)
    login.status = .enabled
    precondition(loginItem().state == .on)
    let modal = app.modal
    var alerts = 0
    app.modal = { alert in
        precondition(alert.messageText == "No se pudo cambiar la apertura al iniciar sesión")
        alerts += 1
        return { .alertFirstButtonReturn }
    }
    login.failing = true
    app.handle(loginItem())
    precondition(loginItem().state == .on)
    login.status = .notRegistered
    app.handle(loginItem())
    precondition(loginItem().state == .off && alerts == 2)
    app.modal = modal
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
    app.makeProcess = { _, _ in
        tool("/usr/bin/printf", ["playing\\nhttps://i.scdn.co/image/test\\nTitle\\nBand"])
    }
    app.menuNeedsUpdate(app.menu)
    precondition(!app.menu.items.contains { $0.representedObject as? String == "songRadio" })
    await eventually("desktop cover") { app.desktopRequest == nil }
    precondition(app.desktopSong.name == "Title" && app.desktopSong.playing && app.desktopSong.cover != nil)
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
    func dragVolume(_ header: NowPlayingView, to value: Double) {
        let slider = header.volume
        slider.doubleValue = value
        precondition(slider.sendAction(slider.action, to: slider.target))
    }
    precondition(!desktopHeader.speaker.isEnabled)
    dragVolume(desktopHeader, to: 42.8)
    precondition(desktopHeader.speaker.isEnabled)
    await eventually("desktop volume") { actions.last?.hasSuffix("set sound volume to 43") == true }
    desktopHeader.speaker.performClick(nil)
    await eventually("desktop mute") { actions.last?.hasSuffix("set sound volume to 0") == true }
    desktopHeader.speaker.performClick(nil)
    await eventually("desktop restore") { actions.last?.hasSuffix("set sound volume to 43") == true }
    precondition(desktopHeader.percentage.stringValue == "43 %")
    app.makeProcess = { _, _ in
        tool(
            "/usr/bin/printf", ["playing\\nhttps://i.scdn.co/image/test\\nTitle\\nBand\\ntrue\\ntrue\\n72\\n"])
    }
    desktopHeader.shuffle.performClick(nil)
    await eventually("desktop shuffle") { app.desktopRequest == nil }
    precondition(actions.last?.contains("set shuffling") == true && desktopHeader.shuffle.state == .on)
    precondition(desktopHeader.repeatButton.title == "Repetir todo")
    precondition(desktopHeader.volume.integerValue == 72 && app.desktopSong.volume == 72)
    app.makeProcess = { _, _ in
        tool(
            "/usr/bin/printf", ["playing\\nhttps://i.scdn.co/image/test\\nTitle\\nBand\\ntrue\\nfalse"]
        )
    }
    desktopHeader.repeatButton.performClick(nil)
    await eventually("desktop repeat") { app.desktopRequest == nil }
    precondition(actions.last?.contains("set repeating") == true && desktopHeader.repeatButton.state == .off)
    actions.removeAll()
    let uri = "spotify:playlist:1234567890abcdefghijkl"
    app.playPlaylist(Playlist(link: uri, name: "List")!)
    precondition(actions.count == 1 && actions.last!.contains(uri))
    app.music(Notification(name: start.name, userInfo: [
        "Name": "New song", "Artwork URL": "https://i.scdn.co/image/test",
    ]))
    precondition(app.desktopRequest == nil && !app.desktopSong.playing)
    let player = app.player
    let socket = FakeSocket()
    player.ws = socket
    player.event(["type": "auth_state", "logged_in": true])
    precondition(!app.local)
    app.menuNeedsUpdate(app.menu)
    precondition(app.menu.items.contains { $0.title == "Escuchar en esta Mac" })
    app.select("activate")
    precondition(socket.command["command"] as? String == "activate")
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
    player.event([
        "type": "playback_state", "status": "paused", "is_active": true,
        "item": ["uri": "spotify:track:abcdefghijkl1234567890", "decorations": ["identity": ["name": "Other"]]],
    ])
    precondition(app.nowPlaying?.title.stringValue == "Other" && app.nowPlaying?.playPause.title == "Reproducir")
    precondition(!app.menu.items.contains { $0.representedObject as? String == "songRadio" })
    precondition(actions.count == 1)
    app.nowPlaying!.shuffle.performClick(nil)
    precondition(socket.command["enabled"] as? Bool == true)
    app.select("")
    let header = app.nowPlaying!
    let count = socket.commands.count
    for value in [0.0, 100.0, 58.7] { dragVolume(header, to: value) }
    app.refresh()
    precondition(header.percentage.stringValue == "59 %")
    await eventually("local volume") { socket.command["volume"] as? Int == 59 }
    precondition(socket.command["command"] as? String == "set_volume" && socket.commands.count == count + 1)
    header.speaker.performClick(nil)
    await eventually("local mute") { socket.command["volume"] as? Int == 0 }
    precondition(header.speaker.title == "Restaurar volumen" && header.volume.integerValue == 0)
    header.speaker.performClick(nil)
    await eventually("local restore") { socket.command["volume"] as? Int == 59 }
    player.event([
        "type": "playback_state", "volume": 100,
        "item": ["decorations": ["identity": ["name": "Other"]]],
    ])
    precondition(header.volume.integerValue == 100 && header.percentage.stringValue == "100 %")
    let next = app.mediaControls.handler(for: .next)
    let status = await Task.detached { next(nil) }.value
    precondition(status == .success && socket.command["command"] as? String == "skip_next")
    precondition(next(nil) == .success)
    let stale = MediaControls(player: player).handler(for: .play)
    let unavailable = await Task.detached { stale(nil) }.value
    precondition(unavailable == .noActionableNowPlayingItem && stale(nil) == .noActionableNowPlayingItem)
    modeTests(app, socket)

    // A delayed slider action must never change the other player's volume.
    let sent = socket.commands.count
    let scripts = actions.count
    dragVolume(header, to: 24)
    app.menuDidClose(app.menu)
    app.toggleMute()
    player.song.active = false
    try await Task.sleep(nanoseconds: 130_000_000)
    precondition(socket.commands.count == sent && actions.count == scripts)
    player.song.active = true
    try await updateTests(app, updater: updater)
    app.select("quit")
    precondition(systemSpy.terminated)
    app.applicationWillTerminate(start)
    precondition(player.ws == nil && !player.closing)
    MediaLaunch.notifications.removeObserver(app)
    try await launcherTests(start)
    print("App lifecycle, desktop controls, shortcut, updates and launcher OK")
}

@MainActor func updateTests(_ app: MenuApp, updater: SPUUpdater) async throws {
    let updates = app.appUpdates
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
    precondition(updates.supportsGentleScheduledUpdateReminders)
    updates.updater(updater, didFindValidUpdate: item)
    precondition(app.bar.button?.title == " ↑")
    app.menuNeedsUpdate(app.menu)
    let options = app.menu.items.first { $0.title == "Opciones" }!.submenu!
    precondition(options.items.contains { $0.title == "Actualizar a Compás 1.1…" })
    app.updating = true
    app.menuNeedsUpdate(app.menu)
    app.updating = false
    updates.standardUserDriverWillFinishUpdateSession()
    precondition(app.bar.button?.title == "")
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

@MainActor func modeTests(_ app: MenuApp, _ socket: FakeSocket) {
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

    var song = Song()
    song.apply([
        "type": "playback_state", "context": ["uri": "spotify:station:artist:abcdefghijkl1234567890"],
        "status": "playing", "available_actions": ["pause": JSON()],
    ])
    header.update(song)
    precondition(header.status.stringValue == "Radio del artista")
    precondition(!header.shuffle.isEnabled && !header.repeatButton.isEnabled)
    song.apply([
        "type": "playback_state", "context": ["uri": "spotify:station:track:1234567890abcdefghijkl"],
        "status": "paused", "available_actions": ["shuffle": JSON(), "set_repeat": JSON()],
    ])
    header.update(song)
    precondition(header.status.stringValue == "Radio de la canción · En pausa")
    precondition(header.shuffle.isEnabled && header.repeatButton.isEnabled)
    print("Shuffle, repeat modes and Spotify playback restrictions OK")
}
