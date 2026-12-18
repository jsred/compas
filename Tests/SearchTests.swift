import AppKit
import AuthenticationServices
import Carbon.HIToolbox

@MainActor
func expectFailure(_ message: String, _ operation: () async throws -> Void) async {
    do {
        try await operation()
        fatalError("Expected failure: " + message)
    } catch { precondition(error.localizedDescription.contains(message), error.localizedDescription) }
}

let clientID = String(repeating: "a", count: 32)
let tokenResponse = Data(#"{"access_token":"access","refresh_token":"refresh","expires_in":3600}"#.utf8)
let resultResponse = Data(
    #"{"tracks":{"items":[{"uri":"spotify:track:1234567890abcdefghijkl","name":"Song"}]},"artists":{"items":[{"uri":"spotify:artist:1234567890abcdefghijkl","name":"Band"}]},"albums":{"items":[{"uri":"spotify:album:1234567890abcdefghijkl","name":"Album"}]},"playlists":{"items":[{"uri":"spotify:playlist:1234567890abcdefghijkl","name":"Mix"}]}}"#
        .utf8)

@MainActor func searchTests() async throws {
    let app = MenuApp()
    app.isolateUI()
    let panel = app.search
    let api = Spotify(http: FakeHTTP.session())
    panel.spotify = api
    let window = NSWindow()
    let loginURL = URL(string: "https://example.org")!
    let session = api.makeLogin(loginURL, nil) { _, _ in }
    _ = api.presentationAnchor(for: session)
    let stub = StubLogin(url: loginURL, callbackURLScheme: nil) { _, _ in }
    precondition(!api.startLogin(stub)())
    panel.present(StubWindow())(nil)
    panel.present = { _ in { _ in } }
    panel.sheet(StubAlert())(window, nil)
    api.startLogin = { _ in { false } }
    await expectFailure("abrir") { try await api.connect(clientID: clientID, window: window) }
    var deny = false
    api.makeLogin = { url, scheme, completion in
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        let state = params.first { $0.name == "state" }!.value!
        precondition(params.contains { $0.name == "code_challenge_method" && $0.value == "S256" })
        precondition(scheme == "compas-jsred")
        let session = ASWebAuthenticationSession(
            url: url, callbackURLScheme: scheme, completionHandler: completion)
        api.startLogin = { _ in
            {
                let callback = URL(string: Spotify.redirect + "?state=" + state + "&code=code")
                completion(deny ? nil : callback, nil)
                return true
            }
        }
        return session
    }
    app.select("search")
    let note = Notification(name: NSControl.textDidChangeNotification)
    let editor = NSTextView()
    func key(_ selector: Selector) -> Bool { panel.control(panel.field, textView: editor, doCommandBy: selector) }
    precondition(panel.table.numberOfRows == 0)
    await expectFailure("Conectá") { _ = try await api.search("q") }
    await expectFailure("Revisá") { try await api.connect(clientID: "?", window: window) }
    deny = true
    await expectFailure("autorizó") { try await api.connect(clientID: clientID, window: window) }
    deny = false
    FakeHTTP.reply = { _ in (400, Data()) }
    await expectFailure("renovar") { try await api.connect(clientID: clientID, window: window) }
    FakeHTTP.reply = { _ in (200, Data(#"{"access_token":"ok"}"#.utf8)) }
    await expectFailure("credenciales") { try await api.connect(clientID: clientID, window: window) }
    FakeHTTP.reply = { _ in (200, tokenResponse) }
    let add = Vault.add
    Vault.add = { _, _ in errSecAuthFailed }
    await expectFailure("Llavero") { try await api.connect(clientID: clientID, window: window) }
    Vault.add = add
    var response = NSApplication.ModalResponse.alertFirstButtonReturn
    var id = "wrong"
    panel.sheet = { alert in
        { _, complete in
            let input = alert.window.initialFirstResponder as! NSTextField
            input.stringValue = id
            complete?(response)
        }
    }
    panel.configure()
    await panel.pending?.value
    precondition(panel.hint.stringValue == "No se pudo conectar")
    response = .alertSecondButtonReturn
    panel.configure()
    precondition(!api.connected)
    response = .alertFirstButtonReturn
    id = clientID
    panel.configure()
    await panel.pending?.value
    precondition(api.connected && api.clientID == clientID && secrets["Spotify Web API"] != nil)
    let auth = ASWebAuthenticationSession(url: URL(string: "https://example.org")!, callbackURLScheme: nil) {
        _, _ in
    }
    _ = api.presentationAnchor(for: auth)
    panel.pasteboard = NSPasteboard.withUniqueName()
    panel.copyRedirect()
    precondition(panel.pasteboard.string(forType: .string) == Spotify.redirect)
    panel.pasteboard.releaseGlobally()
    panel.openDashboard()
    precondition(systemSpy.link?.host == "developer.spotify.com")
    FakeHTTP.reply = { _ in (200, Data("[]".utf8)) }
    panel.field.stringValue = "empty"
    panel.controlTextDidChange(note)
    await panel.pending?.value
    precondition(panel.hint.stringValue == "Sin resultados" && panel.status.stringValue.isEmpty)
    let empty = try await api.search("empty")
    precondition(empty.isEmpty)
    for (code, text) in [
        (-1, "solicitud"), (403, "denegó"), (404, "Dispositivos"), (429, "Demasiadas"), (500, "solicitud"),
        (401, "Volvé"),
    ] {
        FakeHTTP.reply = { req in
            if req.url!.host == "accounts.spotify.com" { return (200, tokenResponse) }
            precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer access")
            return (code, Data())
        }
        await expectFailure(text) { _ = try await api.search("band") }
    }
    let fresh = Spotify(http: FakeHTTP.session())
    FakeHTTP.reply = { req in
        if req.url!.host == "accounts.spotify.com" { return (200, Data(#"{"access_token":"another"}"#.utf8)) }
        return (200, resultResponse)
    }
    async let a = fresh.search("a")
    async let b = fresh.search("b")
    let pair = try await (a, b)
    precondition(pair.0.count == 4 && pair.1.count == 4)
    FakeHTTP.reply = { _ in (500, Data()) }
    panel.field.stringValue = "error"
    panel.controlTextDidChange(note)
    await panel.pending?.value
    precondition(panel.hint.stringValue == "No se pudo buscar")
    FakeHTTP.reply = { req in
        precondition(req.url!.path == "/v1/search")
        return (200, resultResponse)
    }
    panel.field.stringValue = "stale"
    panel.controlTextDidChange(note)
    panel.field.stringValue = "music"
    panel.controlTextDidChange(note)
    await panel.pending?.value
    let table = panel.table
    precondition(table.numberOfRows == 8 && table.selectedRow == 1)
    for row in 0..<table.numberOfRows {
        let heading = row.isMultiple(of: 2)
        precondition(panel.tableView(table, shouldSelectRow: row) != heading)
        precondition(panel.tableView(table, heightOfRow: row) == (heading ? 26 : 46))
        let view = panel.tableView(table, viewFor: nil, row: row)!
        view.layout()
        if let cell = view as? ResultCell { precondition(!cell.name.stringValue.isEmpty) }
    }
    precondition(ResultCell(coder: NSCoder()) == nil && NowPlayingView(coder: NSCoder()) == nil)
    let cell = ResultCell(frame: NSRect(x: 0, y: 0, width: 200, height: 48))
    cell.detail.stringValue = "Artist"
    cell.layout()
    precondition(cell.name.frame.origin.y == 23)
    panel.clicked()
    precondition(!key(#selector(NSResponder.moveLeft(_:))))
    precondition(key(#selector(NSResponder.moveDown(_:))) && table.selectedRow == 3)
    precondition(key(#selector(NSResponder.moveUp(_:))) && table.selectedRow == 1)
    precondition(key(#selector(NSResponder.moveDown(_:))) && table.selectedRow == 3)
    FakeHTTP.reply = { _ in (404, Data()) }
    precondition(key(#selector(NSResponder.insertNewline(_:))))
    await panel.pending?.value
    precondition(panel.status.stringValue.contains("Dispositivos"))
    FakeHTTP.reply = { req in
        precondition(req.url!.path == "/v1/me/player/play" && req.httpMethod == "PUT")
        return (204, Data())
    }
    try await api.play(pair.0[0])
    precondition(key(#selector(NSResponder.insertNewline(_:))))
    await panel.pending?.value
    let socket = FakeSocket()
    app.player.ws = socket
    app.player.logged = true
    FakeHTTP.reply = { _ in (200, resultResponse) }
    panel.field.stringValue = "again"
    panel.controlTextDidChange(note)
    await panel.pending?.value
    precondition(key(#selector(NSResponder.insertNewline(_:))))
    precondition(socket.command["uri"] as? String == pair.0[0].uri)
    precondition(key(#selector(NSResponder.cancelOperation(_:))))
    panel.windowWillClose(note)
    response = .alertThirdButtonReturn
    panel.configure()
    precondition(!api.connected && secrets["Spotify Web API"] == nil)
    let data = try Data(contentsOf: URL(fileURLWithPath: "Assets/Compas.png"))
    FakeHTTP.reply = { _ in (200, data) }
    let paused = NowPlayingView()
    paused.update(Song(name: "Test"))
    precondition(paused.status.stringValue == "En pausa")
    let cover = CoverView()
    let url = URL(string: "https://i.scdn.co/image/test")!
    precondition(CoverView.soloist(["visual_identity": ["cover": [["url": url.absoluteString]]]]) == url)
    FakeHTTP.reply = { _ in (404, Data()) }
    cover.show(URL(string: "https://i.scdn.co/image/missing"))
    await eventually("bad artwork") { cover.task == nil }
    precondition(cover.contentTintColor != nil)
    cover.show(URL(string: "https://i.scdn.co/image/stale"))
    cover.show(nil)
    FakeHTTP.reply = { _ in (200, data) }
    cover.show(url)
    cover.show(url)
    await eventually("cover") { cover.image?.isTemplate == false }
    let cached = CoverView()
    cached.show(url)
    precondition(cached.image === cover.image)
    print("OAuth, refresh, search, playback, keyboard navigation and cached artwork OK")
}
