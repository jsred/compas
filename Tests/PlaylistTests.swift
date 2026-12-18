import AppKit

@MainActor func playlistTests() async throws {
    let app = MenuApp()
    app.isolateUI()
    let uri = "spotify:playlist:1234567890abcdefghijkl"
    precondition(Playlist(context: [:]) == nil)
    precondition(Playlist(link: uri, name: "")?.title == "Playlist · ghijkl")
    let long = Playlist(link: uri, name: String(repeating: "z", count: 120))!
    precondition(long.title.count == 50 && long.title.last == "…")
    let entry = Playlist(link: uri, name: "Collection")!
    app.library.save(Playlist(link: uri, name: "")!)
    app.library.observe(entry)
    precondition(app.library.saved == [entry])
    let file = home.appendingPathComponent("playlists.json")
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    try Data("invalid".utf8).write(to: file)
    app.library = PlaylistStore(file: file)
    app.library.save(entry)
    app.menuNeedsUpdate(app.menu)
    precondition(app.library.error && (try? String(contentsOf: file, encoding: .utf8)) == "invalid")
    let broken = PlaylistStore(file: file.appendingPathComponent("no-directory"))
    broken.save(entry)
    precondition(broken.error)
    let state: JSON = ["saved": [], "mixes": [["id": entry.id, "name": entry.name]], "recent": [], "hidden": []]
    try JSONSerialization.data(withJSONObject: state).write(to: file)
    app.library = PlaylistStore(file: file)
    app.library.observe(entry)
    app.menuNeedsUpdate(app.menu)
    precondition(app.library.recent.isEmpty && app.library.mixes == [entry])
    var prompts = 0
    app.modal = { alert in
        {
            prompts += 1
            guard let view = alert.accessoryView else { return .alertFirstButtonReturn }
            let fields = view.subviews.compactMap { $0 as? NSTextField }
            fields[0].stringValue = prompts == 1 ? "bad" : uri
            return .alertFirstButtonReturn
        }
    }
    app.select("addPlaylist")
    precondition(prompts == 2 && app.library.saved == [entry] && app.library.mixes.isEmpty)
    app.library.save(entry)
    app.useSectionHeaders = false
    app.menuNeedsUpdate(app.menu)
    let playlists = app.menu.items.first { $0.title == "Playlists" }!.submenu!
    precondition(playlists.items.contains { $0.title == "Guardadas en Compás" })
    app.select("playlist:" + entry.id)
    precondition(prompts == 3)
    for number in 0...9 {
        let link = "spotify:playlist:1234567890abcdefghijk" + String(number)
        app.library.observe(Playlist(link: link, name: "List \(number)")!)
    }
    precondition(app.library.recent.count == 8 && app.library.recent.first?.name == "List 9")
    app.library.remove(entry.id)
    app.library = PlaylistStore(file: file)
    precondition(app.library.saved.isEmpty && app.library.recent.count == 8)
    app.library = PlaylistStore(file: file)
    try JSONSerialization.data(withJSONObject: state).write(to: file)
    app.library = PlaylistStore(file: file)
    app.library.remove(entry.id)
    precondition(app.library.mixes.isEmpty)
    print("Playlist recovery, validation, menus and recent history OK")
}
