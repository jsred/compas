import AppKit
import Security

typealias JSON = [String:Any]
let fm = FileManager.default
var home = fm.homeDirectoryForCurrentUser
let root = home.appendingPathComponent("Library/Application Support/Compas")
let dataDir = root.appendingPathComponent("Player")
let cache = home.appendingPathComponent("Library/Caches/local.julian.compasmusica")
let binary = root.appendingPathComponent("soloist")
let keyPath = dataDir.appendingPathComponent("credentials/api_key")
let desktopID = "com.spotify.client"

enum Vault {
    static var delete = SecItemDelete
    static var copyMatching = SecItemCopyMatching
    static var update = SecItemUpdate
    static var add = SecItemAdd
    static let match: JSON = [kSecClass as String:kSecClassGenericPassword,
                              kSecAttrService as String:"local.julian.compasmusica",
                              kSecAttrAccount as String:"Spotify Soloist"]
    static func remove(account: String) {
        var query = match
        query[kSecAttrAccount as String] = account
        _ = delete(query as CFDictionary)
    }
    static func read(account: String = "Spotify Soloist") -> Data? {
        var query = match
        query[kSecAttrAccount as String] = account
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard copyMatching(query as CFDictionary, &value) == errSecSuccess else { return nil }
        return value as? Data
    }
    static func store(_ data: Data, account: String = "Spotify Soloist") -> Bool {
        var match = Self.match
        match[kSecAttrAccount as String] = account
        guard let text = String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !text.isEmpty, text.utf8.count < 8192, !text.contains(where: {$0.isWhitespace}) else {return false}
        let fields = [kSecValueData as String: Data(text.utf8)]
        let result = update(match as CFDictionary,fields as CFDictionary)
        if result == errSecItemNotFound {
            match[kSecValueData as String] = fields[kSecValueData as String]
            return add(match as CFDictionary,nil) == errSecSuccess
        }
        return result == errSecSuccess
    }
}

enum RepeatMode: String {
    case off, context, track
}

struct Song {
    var name = ""
    var artist = ""
    var trackURI: String?
    var radioURI: String? {
        guard let trackURI,
              trackURI.range(of: #"\Aspotify:track:[A-Za-z0-9]{22}\z"#, options: .regularExpression) != nil
        else { return nil }
        return "spotify:station:track:" + trackURI.suffix(22)
    }
    var artistURI: String?
    var contextURI: String?
    var idle = false
    var canShuffle = true
    var canRepeat = true
    var repeatMode = RepeatMode.off
    var cover: URL?
    var duration: TimeInterval?
    var position: TimeInterval?
    var playing = false
    var volume = 40
    var shuffle = false
    var active = false
    var playlist: Playlist?
    mutating func apply(_ obj: JSON) {
        if obj["context"] != nil || obj["type"] as? String == "playback_state" {
            let context = obj["context"] as? JSON
            contextURI = context?["uri"] as? String
            playlist = context.flatMap(Playlist.init(context:))
        }
        if let status = obj["status"] as? String { playing = status == "playing"; idle = status == "idle" }
        if let number = obj["volume"] as? Int { volume = max(0,min(100,number)) }
        let options = obj["options"] as? JSON
        if let enabled = options?["shuffle"] as? Bool { shuffle = enabled }
        if let value = options?["repeat"] as? String, let mode = RepeatMode(rawValue: value) { repeatMode = mode }
        if let actions = obj["available_actions"] as? JSON {
            canShuffle = actions["shuffle"] != nil
            canRepeat = actions["set_repeat"] != nil
        }
        if let current = obj["is_active"] as? Bool {active = current}
        if obj["type"] as? String == "playback_state" {
            let timing = obj["position"] as? JSON
            position = (timing?["position_ms"] as? Double).map { $0 / 1000 }
            duration = nil
        }
        if let item = obj["item"] as? JSON {
            trackURI = item["uri"] as? String
            let dec = item["decorations"] as? JSON ?? [:]
            let playback = dec["playback"] as? JSON
            duration = (playback?["duration_ms"] as? Double).map { $0 / 1000 }
            cover = CoverView.soloist(dec)
            name = (dec["identity"] as? JSON)?["name"] as? String ?? ""
            let creators = dec["creators"] as? [JSON] ?? []
            artistURI = (creators.first?["entity"] as? JSON)?["uri"] as? String
            artist = creators.compactMap { creator -> String? in
                let decoration = (creator["entity"] as? JSON)?["decorations"] as? JSON
                return (decoration?["identity"] as? JSON)?["name"] as? String
            }.joined(separator:", ")
        } else if obj["type"] as? String == "playback_state" {
            trackURI = nil
            artistURI = nil
            name = ""
            artist = ""
            cover = nil
        }
    }
}

func process(_ url:URL, _ args:[String]) -> Process {
    let p = Process()
    p.executableURL = url
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    return p
}

protocol PlaybackSocket: AnyObject {
    func resume()
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
    func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void)
    func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)
}
extension URLSessionWebSocketTask: PlaybackSocket {}

@MainActor final class Player {
    var makeSocket: (URL) -> PlaybackSocket = URLSession.shared.webSocketTask(with:)
    var makeProcess = process
    var child: Process?
    // Al actualizar la app, conservar la reproducción del motor que sigue vivo.
    private var attached: pid_t?
    private func livePID() -> pid_t? {
        guard let raw = try? String(contentsOf:dataDir.appendingPathComponent("soloist.pid"),encoding:.utf8),
              let pid = pid_t(raw.trimmingCharacters(in:.whitespacesAndNewlines)), pid > 1 else {return nil}
        var path = [CChar](repeating:0,count:4096)
        guard proc_pidpath(pid,&path,4096) > 0, String(cString:path) == binary.path else {return nil}
        return pid
    }
    func attach() -> Bool {
        guard let pid = livePID(), let address = endpoint(pid) else {return false}
        attached = pid
        openSocket(address)
        return true
    }
    private func stopAttached() {
        if let pid = attached, livePID() == pid {kill(pid,SIGTERM)}
        attached = nil
    }
    private func endpoint(_ pid:pid_t) -> URL? {
        func field(_ file:String) -> String {
            (try? String(contentsOf:dataDir.appendingPathComponent(file),encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        }
        guard field("soloist.pid") == String(pid), field("ws.addr") == "127.0.0.1",
              let port = UInt16(field("ws.port")),port > 0 else {return nil}
        return URL(string:"ws://127.0.0.1:\(port)")
    }
    var ws: PlaybackSocket?
    var song = Song()
    var logged = false
    var message = ""
    var changed: () -> Void = {}
    var closing = false
    var onStop: (() -> Void)?
    func start(_ key:Data) {
        if attached != nil {
            unplug()
            stopAttached()
            waitForExit(key,0)
            return
        }
        if let child, child.isRunning {
            onStop = { [weak self] in self?.start(key) }
            child.terminate()
            return
        }
        do {
            try fm.createDirectory(at:dataDir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try fm.createDirectory(at:cache,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let setup = makeProcess(binary, ["setup-api-key","-D",dataDir.path])
            let pipe = Pipe()
            setup.standardInput = pipe
            try setup.run()
            try pipe.fileHandleForWriting.write(contentsOf:key + Data([10]))
            try pipe.fileHandleForWriting.close()
            setup.waitUntilExit()
            guard setup.terminationStatus == 0 else {
                message = "Revisá la clave de Soloist o actualizalo"
                changed()
                return
            }
            let p = makeProcess(binary,["-n","Compás Mac","-D",dataDir.path,"-C",cache.path,"-z","250","-w","127.0.0.1:0"])
            p.terminationHandler = { [weak self] proc in
                DispatchQueue.main.async {
                    guard let self, proc === self.child else {return}
                    self.child = nil
                    self.unplug()
                    try? fm.removeItem(at:keyPath)
                    self.message = proc.terminationStatus == 10 ? "Actualizá Soloist para seguir escuchando" : "Soloist está detenido"
                    let next = self.onStop
                    self.onStop = nil
                    self.changed()
                    if !self.closing { next?() }
                }
            }
            try p.run()
            child = p
            message = "Conectando con Soloist…"
            changed()
            connect(p,0)
        } catch {
            try? fm.removeItem(at:keyPath)
            message = "No se pudo iniciar Soloist"
            changed()
        }
    }
    func waitForExit(_ key:Data, _ attempt:Int) {
        if closing { return }
        if livePID() == nil { start(key); return }
        if attempt > 50 {message = "Soloist sigue activo"; _ = attach(); changed(); return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1) { self.waitForExit(key,attempt+1) }
    }
    func unplug() {
        pendingRadio = nil
        let current = ws
        ws = nil
        current?.cancel(with:.goingAway,reason:nil)
        logged = false
        song = Song()
    }
    func stop() {
        closing = true
        stopAttached()
        unplug()
        if let child, child.isRunning { child.terminate() }
        try? fm.removeItem(at:keyPath)
    }
    func connect(_ p:Process, _ attempt:Int) {
        guard !closing, p === child, p.isRunning else { return }
        guard let address = endpoint(p.processIdentifier) else {
            if attempt > 60 { p.terminate(); return }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [weak self] in self?.connect(p,attempt+1) }
            return
        }
        // Soloist ya leyó la clave. La copia permanente queda en el Llavero.
        try? fm.removeItem(at:keyPath)
        openSocket(address)
    }
    private func openSocket(_ address:URL) {
        let socket = makeSocket(address)
        ws = socket
        socket.resume()
        receive(socket)
    }
    func receive(_ socket: PlaybackSocket) {
        let identity = ObjectIdentifier(socket)
        socket.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, let socket = self.ws, ObjectIdentifier(socket) == identity else {return}
                switch result {
                case .success(let frame):
                    if case .string(let text) = frame,
                       let obj = try? JSONSerialization.jsonObject(with:Data(text.utf8)) as? JSON {
                        self.event(obj)
                    }
                    self.receive(socket)
                case .failure:
                    self.unplug()
                    self.message = "Reconectando…"
                    self.changed()
                    if self.attached != nil {
                        DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                            guard !self.closing, self.attached != nil else {return}
                            if !self.attach() {
                                self.attached = nil
                                self.message = "Soloist está detenido. Reinicialo desde Opciones."
                                self.changed()
                            }
                        }
                    } else if let proc = self.child {
                        DispatchQueue.main.asyncAfter(deadline:.now()+3) { self.connect(proc,0) }
                    }
                }
            }
        }
    }
    func event(_ obj:JSON) {
        switch obj["type"] as? String {
        case "auth_state":
            logged = obj["logged_in"] as? Bool == true
            message = logged ? "" : "En Spotify, elegí «Compás Mac» en Dispositivos"
            if logged { song.apply(obj); send("get_state") } else { pendingRadio = nil; song = Song() }
        case "playback_state":
            song.apply(obj)
            if let request = pendingRadio, song.contextURI == request.station && song.playing {
                pendingRadio = nil
            }
            message = ""
        case "options_changed":
            song.apply(obj)
        case "context_changed","playback_changed","volume_changed","track_changed","active_changed":
            if logged {send("get_state")}
            return
        case "error": message = "Spotify no pudo ejecutar la acción"
        default: return
        }
        changed()
    }
    private final class RadioRequest {
        let station: String
        let track: String
        let fallback: String?

        init(station: String, track: String, fallback: String?) {
            self.station = station
            self.track = track
            self.fallback = fallback
        }
    }
    private var pendingRadio: RadioRequest?
    var startingRadio: Bool { pendingRadio != nil }

    func startRadio(from seed: Song) {
        guard logged, let station = seed.radioURI, let track = seed.trackURI else { return }
        let artist = song.trackURI == track ? song.artistURI : seed.artistURI
        var fallback: String?
        if let artist, artist.range(of: #"\Aspotify:artist:[A-Za-z0-9]{22}\z"#, options: .regularExpression) != nil {
            fallback = "spotify:station:artist:" + artist.suffix(22)
        }
        requestRadio(RadioRequest(station: station, track: track, fallback: fallback))
    }

    private func requestRadio(_ request: RadioRequest) {
        send("play", ["uri": request.station])
        pendingRadio = request
        message = ""
        changed()
        // Soloist puede aceptar play y después quedar en idle sin emitir un error.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.pendingRadio === request else { return }
            self.send("get_state")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                guard self.pendingRadio === request else { return }
                self.pendingRadio = nil
                if self.song.idle {
                    if let artist = request.fallback {
                        self.requestRadio(RadioRequest(station: artist, track: request.track, fallback: nil))
                        return
                    }
                    self.send("play", ["uri": request.track])
                    self.message = "Radio no disponible. Volviendo a la canción…"
                }
                self.changed()
            }
        }
    }

    func setRepeat(_ mode: RepeatMode) {
        if mode == .track {
            send("set_repeat_context", ["enabled": false])
            send("set_repeat_track", ["enabled": true])
        } else {
            send("set_repeat_track", ["enabled": false])
            send("set_repeat_context", ["enabled": mode == .context])
        }
    }

    func send(_ command:String, _ fields:JSON = [:]) {
        if ["play","pause","skip_next","skip_prev","activate"].contains(command) { pendingRadio = nil }
        var request = fields
        request["type"] = "command"
        request["command"] = command
        guard JSONSerialization.isValidJSONObject(request),
              let data = try? JSONSerialization.data(withJSONObject:request) else {return}
        ws?.send(.string(String(decoding:data,as:UTF8.self))) { [weak self] error in
            if error != nil {
                DispatchQueue.main.async {self?.message = "No se pudo enviar el comando"; self?.changed()}
            }
        }
    }
}

@MainActor final class MenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var modal = NSAlert.runModal
    var makeProcess = process
    var motorURL = Bundle.main.url(forResource: "motor", withExtension: "sh")
    var desktopApps = NSRunningApplication.runningApplications(withBundleIdentifier:)
    var execute = NSAppleScript.executeAndReturnError
    var click = NSControl.performClick
    var arguments = CommandLine.arguments
    let player = Player()
    lazy var mediaControls = MediaControls(player: player)
    var library = PlaylistStore()
    var useSectionHeaders = true
    let menu = NSMenu()
    var menuIsOpen = false
    var bar: NSStatusItem!
    var desktopSong = Song()
    weak var nowPlaying: NowPlayingView?
    weak var radioItem: NSMenuItem?
    @MainActor lazy var search = SearchPanel(app: self)
    var shortcutKey = SearchShortcut.defaultKey
    var shortcut: SearchShortcut?
    var desktopRequest: Process?
    let appUpdates = AppUpdates()
    var updating = false
    var hasKey = false
    var desktopRunning:Bool { !desktopApps(desktopID).isEmpty }
    var local:Bool { player.logged && (player.song.active || !desktopRunning) }
    func applicationDidFinishLaunching(_ note:Notification) {
        library = PlaylistStore(file:root.appendingPathComponent("playlists.json"))
        bar = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        bar.button?.image = icon("music.note","Compás")
        bar.button?.setAccessibilityLabel("Compás")
        bar.menu = menu
        shortcut = SearchShortcut(keyCode: shortcutKey) { [weak self] in self?.search.show() }
        menu.delegate = self
        menu.autoenablesItems = false
        setupMediaLaunch()
        if MediaLaunch.defaults.bool(forKey: "restoreMediaLauncher") {
            MediaLaunch.defaults.removeObject(forKey: "restoreMediaLauncher")
            if [.notRegistered, .notFound].contains(MediaLaunch.service.status) { toggleMediaLaunch() }
        }
        player.changed = { [weak self] in self?.refresh() }
        DistributedNotificationCenter.default().addObserver(self, selector:#selector(music(_:)),name:Notification.Name("com.spotify.client.PlaybackStateChanged"),object:nil)
        if player.attach() {
            hasKey = true
        } else if let key = Vault.read() {
            hasKey = true
            player.start(key)
        }
        refresh()
    }
    func applicationWillTerminate(_ note:Notification) {
        mediaControls.stop()
        if appUpdates.relaunching { player.unplug() } else { player.stop() }
    }
    @objc func music(_ note:Notification) {
        let info = note.userInfo ?? [:]
        if let desktopRequest, desktopRequest.isRunning { desktopRequest.terminate() }
        desktopRequest = nil
        desktopSong.trackURI = info["Track ID"] as? String
        desktopSong.cover = CoverView.url(info["Artwork URL"])
        desktopSong.name = info["Name"] as? String ?? ""
        desktopSong.artist = info["Artist"] as? String ?? ""
        desktopSong.playing = info["Player State"] as? String == "Playing"
        refresh()
    }
    func refresh() {
        let wasRegistered = mediaControls.registered
        mediaControls.update()
        if wasRegistered != mediaControls.registered { publishMediaState() }
        if player.logged, player.song.active, let list = player.song.playlist {library.observe(list)}
        let song = local ? player.song : desktopSong
        updateNowPlaying(song)
        if nowPlaying != nil && !local { loadDesktopMetadata() }
        bar.button?.toolTip = song.name.isEmpty ? "Compás · Spotify" : [song.name,song.artist].filter{!$0.isEmpty}.joined(separator:" — ")
    }
    func updateNowPlaying(_ song: Song) {
        var display = song
        if player.logged {
            display.shuffle = player.song.shuffle
            display.repeatMode = player.song.repeatMode
            display.canShuffle = player.song.canShuffle
            display.canRepeat = player.song.canRepeat
            display.contextURI = player.song.contextURI
        }
        nowPlaying?.update(display)
        radioItem?.isHidden = song.radioURI == nil
        radioItem?.title = player.startingRadio ? "Iniciando radio…" : "Iniciar radio de la canción"
        radioItem?.isEnabled = player.logged && !player.startingRadio
        radioItem?.toolTip = player.logged ? nil : "Conectá Soloist para iniciar la radio de una canción."
    }
    func icon(_ name:String, _ label:String) -> NSImage? {
        let image = NSImage(systemSymbolName:name,accessibilityDescription:label)
        image?.isTemplate = true
        return image
    }
    @discardableResult
    func add(_ name:String, _ symbol:String = "", _ action:String = "", to parent:NSMenu? = nil) -> NSMenuItem {
        let item = NSMenuItem(title:name,action:action.isEmpty ? nil : #selector(handle(_:)),keyEquivalent:"")
        item.target = self
        item.representedObject = action
        item.isEnabled = !action.isEmpty
        if !symbol.isEmpty { item.image = icon(symbol,name) }
        (parent ?? menu).addItem(item)
        return item
    }
    // La notificación de Spotify puede omitir la carátula o el identificador.
    func loadDesktopMetadata(force: Bool = false) {
        guard desktopRunning, force || desktopSong.cover == nil || desktopSong.trackURI == nil,
              desktopRequest == nil else { return }
        let p = makeProcess(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", """
        if application id "com.spotify.client" is running then
            tell application id "com.spotify.client"
                set song to current track
                set artworkURL to ""
                try
                    set artworkURL to artwork url of song
                end try
                return (id of song) & linefeed & (player state as text) & linefeed & artworkURL & linefeed & (name of song) & linefeed & (artist of song) & linefeed & (shuffling as text) & linefeed & (repeating as text)
            end tell
        end if
        """])
        let pipe = Pipe()
        p.standardOutput = pipe
        desktopRequest = p
        p.terminationHandler = { [weak self] proc in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let parts = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
            DispatchQueue.main.async {
                guard let self, self.desktopRequest === proc else { return }
                self.desktopRequest = nil
                guard parts.count >= 5, !self.local else { return }
                self.desktopSong.trackURI = parts[0]
                self.desktopSong.playing = parts[1] == "playing"
                self.desktopSong.cover = CoverView.url(parts[2])
                self.desktopSong.name = parts[3]
                self.desktopSong.artist = parts[4]
                if parts.count >= 7 {
                    self.desktopSong.shuffle = parts[5] == "true"
                    self.desktopSong.repeatMode = parts[6] == "true" ? .context : .off
                }
                self.updateNowPlaying(self.desktopSong)
            }
        }
        do { try p.run() } catch { desktopRequest = nil }
    }
    func menuWillOpen(_ menu: NSMenu) { menuIsOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false; nowPlaying = nil }
    func menuNeedsUpdate(_ source:NSMenu) {
        guard source === menu else {return}
        nowPlaying = nil
        radioItem = nil
        menu.removeAllItems()
        let usingLocal = local
        let running = desktopRunning
        let song = usingLocal ? player.song : desktopSong
        if usingLocal ? !song.name.isEmpty : running {
            let header = NowPlayingView()
            for (button, action) in [(header.shuffle, #selector(toggleShuffle)),
                                     (header.previous, #selector(previousTrack)),
                                     (header.playPause, #selector(togglePlayback)),
                                     (header.next, #selector(nextTrack)),
                                     (header.repeatButton, #selector(toggleRepeat))] {
                button.target = self
                button.action = action
            }
            nowPlaying = header
            let headerItem = add(song.name)
            headerItem.isEnabled = true
            headerItem.view = header
            radioItem = add("Iniciar radio de la canción", "dot.radiowaves.left.and.right", "songRadio")
            updateNowPlaying(song)
            if !usingLocal { loadDesktopMetadata(force: !player.logged) }
            menu.addItem(.separator())
        } else if player.startingRadio {
            add("Iniciando radio…", "dot.radiowaves.left.and.right")
        } else { add(usingLocal ? "Compás Mac" : "Compás") }
        let find = add("Buscar en Spotify…", "magnifyingglass", "search")
        if shortcut != nil {
            find.keyEquivalent = "f"
            find.keyEquivalentModifierMask = [.control, .option]
        }
        if !player.message.isEmpty { add(player.message) }
        if player.logged && !player.song.active {
            add("Escuchar en esta Mac","hifispeaker","activate")
        }
        playlistMenu()
        if usingLocal || running {
            if !usingLocal {add("Controlando Spotify de escritorio")}
            menu.addItem(.separator())
            if usingLocal && song.name.isEmpty {
                add("Reproducir", "play.fill", "play")
                add("Anterior", "backward.fill", "skip_prev")
                add("Siguiente", "forward.fill", "skip_next")
                menu.addItem(.separator())
            }
            let volume = NSMenu()
            volume.autoenablesItems = false
            let label = usingLocal ? "Volumen · \(song.volume) %" : "Volumen"
            let parent = add(label,"speaker.wave.2.fill")
            parent.isEnabled = true
            parent.submenu = volume
            for level in stride(from:100,through:0,by:-10) {
                let item = add(level == 0 ? "Silenciar" : "\(level) %","","\(usingLocal ? "vol" : "deskvol")-\(level)",to:volume)
                if usingLocal && song.volume == level {item.state = .on}
            }
        } else if !hasKey {
            add("Abrir Spotify","arrow.up.right.square","open")
        }
        menu.addItem(.separator())
        if !hasKey { add("Conectar Soloist…","key","key") }
        let options = NSMenu()
        options.autoenablesItems = false
        let parent = add("Opciones","gearshape")
        parent.isEnabled = true
        parent.submenu = options
        let state = MediaLaunch.service.status
        let launcher = add(state == .requiresApproval ? "Autorizar teclas multimedia…" : "Abrir Compás con teclas multimedia",
                           "keyboard", "mediaLaunch", to: options)
        launcher.state = state == .enabled ? .on : .off
        launcher.toolTip = "Mantener un auxiliar al iniciar sesión para abrir el menú cuando no hay reproducción."
        if hasKey { add("Cambiar clave…","key","key",to:options) }
        add("Obtener clave de Soloist…","arrow.up.right","dashboard",to:options)
        if hasKey {add("Reiniciar Soloist","arrow.clockwise","restart",to:options)}
        add(updating ? "Actualizando Soloist…" : (fm.isExecutableFile(atPath: binary.path) ? "Actualizar Soloist" : "Instalar Soloist"),"arrow.down.circle",updating ? "" : "update",to:options)
        options.addItem(.separator())
        add("Compás " + AppUpdates.version, to: options)
        let busy = updating || appUpdates.checking
        add(appUpdates.checking ? "Buscando actualizaciones…" : "Buscar actualizaciones…",
            "arrow.triangle.2.circlepath", busy ? "" : "checkUpdates", to: options)
        if let version = appUpdates.available {
            add("Actualizar a Compás " + version + "…", "arrow.down.app", busy ? "" : "checkUpdates", to: options)
        }
        add("Salir de Compás","power","quit").keyEquivalent = "q"
    }
    func alert(_ title:String,_ text:String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        MediaLaunch.application.activate(ignoringOtherApps: true)
        _ = modal(a)()
    }
    func setup() {
        let a = NSAlert()
        a.messageText = "Conectar Spotify Soloist"
        a.informativeText = "Ingresá tu clave personal de Soloist. Se guardará en el Llavero de esta Mac."
        let field = NSSecureTextField(frame:NSRect(x:0,y:0,width:310,height:24))
        field.placeholderString = "Clave de Soloist"
        a.accessoryView = field
        a.window.initialFirstResponder = field
        a.addButton(withTitle:"Conectar")
        a.addButton(withTitle:"Cancelar")
        MediaLaunch.application.activate(ignoringOtherApps: true)
        guard modal(a)() == .alertFirstButtonReturn else {return}
        let key = Data(field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).utf8)
        guard Vault.store(key) else {alert("No se guardó la clave","Revisá la clave y el acceso al Llavero.");return}
        hasKey = true
        player.start(key)
    }
    @objc func previousTrack() {
        if local { player.send("skip_prev") } else { desktop("previous track") }
    }

    @objc func togglePlayback() {
        if local { player.send(player.song.playing ? "pause" : "play") } else { desktop("playpause") }
    }

    @objc func nextTrack() {
        if local { player.send("skip_next") } else { desktop("next track") }
    }

    @objc func toggleShuffle() {
        if player.logged {
            player.send("set_shuffle", ["enabled": !player.song.shuffle])
        } else {
            desktop("set shuffling to not shuffling")
            loadDesktopMetadata(force: true)
        }
    }

    @objc func toggleRepeat() {
        if player.logged {
            switch player.song.repeatMode {
            case .off: player.setRepeat(.context)
            case .context: player.setRepeat(.track)
            case .track: player.setRepeat(.off)
            }
        } else {
            desktop("set repeating to not repeating")
            loadDesktopMetadata(force: true)
        }
    }

    func desktop(_ action:String) {
        guard desktopRunning else {return}
        let script = NSAppleScript(source:"tell application id \"com.spotify.client\" to \(action)")
        var error:NSDictionary?
        if let script { _ = execute(script)(&error) }
        if error != nil {alert("No se pudo controlar Spotify","Revisá el permiso de Compás en Configuración del Sistema → Privacidad y seguridad → Automatización.")}
    }
    func update() {
        guard !updating, let path = motorURL else {return}
        updating = true
        let p = makeProcess(URL(fileURLWithPath:"/bin/zsh"),[path.path])
        p.terminationHandler = { proc in
            DispatchQueue.main.async {
                self.updating = false
                if proc.terminationStatus == 0 {
                    if let key = Vault.read() {self.player.start(key)}
                } else {
                    self.alert("No se pudo actualizar Soloist","Verificá tu conexión y volvé a intentar.")
                }
            }
        }
        do {try p.run()} catch {updating = false; alert("No se pudo actualizar Soloist",error.localizedDescription)}
    }
    @MainActor @objc func handle(_ item:NSMenuItem) {
        guard let action = item.representedObject as? String else {return}
        if action.hasPrefix("playlist:"), let list = library.all.first(where:{$0.id == String(action.dropFirst("playlist:".count))}) {
            playPlaylist(list)
            return
        }
        if action.hasPrefix("removePlaylist:") {
            library.remove(String(action.dropFirst("removePlaylist:".count)))
            return
        }
        switch action {
        case "songRadio":
            let song = local ? player.song : desktopSong
            player.startRadio(from: song)
        case "checkUpdates": appUpdates.check(from: self)
        case "mediaLaunch": toggleMediaLaunch()
        case "search": search.show()
        case "addPlaylist": addByLink()
        case "saveCurrent": if let list = player.song.playlist {library.save(list)}
        case "quit": MediaLaunch.application.terminate(nil)
        case "key": setup()
        case "dashboard": _ = MediaLaunch.workspace.open(URL(string:"https://developer.spotify.com/dashboard/soloist")!)
        case "open":
            if let app = MediaLaunch.workspace.urlForApplication(withBundleIdentifier: desktopID) {
                MediaLaunch.workspace.openApplication(at: app, configuration: .init(), completionHandler: nil)
            }
        case "restart": if let key = Vault.read() {player.start(key)} else {setup()}
        case "update": update()
        case "activate","play","skip_next","skip_prev": player.send(action)
        default:
            guard let level = Int(action.split(separator:"-").last ?? ""), (0...100).contains(level) else {return}
            if action.hasPrefix("deskvol-") {desktop("set sound volume to \(level)")}
            if action.hasPrefix("vol-") {player.send("set_volume",["volume":level])}
        }
    }
}

#if !TESTING
@main
#endif
enum Compas {
    static func command(_ arguments: [String], input: FileHandle = .standardInput) -> Int32? {
        do {
            if arguments.contains("--unregister-media-launch") {
                try MediaLaunch.service.unregister()
                return 0
            }
            if arguments.contains("--enable-media-launch") {
                if [.notRegistered, .notFound].contains(MediaLaunch.service.status) {
                    try MediaLaunch.service.register()
                }
                print("Media launcher:", MediaLaunch.service.status.rawValue)
                return MediaLaunch.service.status == .enabled ? 0 : 1
            }
            if arguments.contains("--import-key") {
                let key = input.readDataToEndOfFile()
                return Vault.store(key) && Vault.read() != nil ? 0 : 1
            }
            return nil
        } catch {
            print(error as NSError)
            return 1
        }
    }

    @MainActor static func main() {
        umask(0o077)
        if let code = command(CommandLine.arguments) { exit(code) }
        let app = NSApplication.shared
        let delegate = MenuApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { MediaLaunch.application.run() }
    }
}
