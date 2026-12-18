import AppKit

struct Playlist: Codable, Equatable {
    let id: String
    let name: String
    var uri: String { "spotify:playlist:" + id }

    static func parse(_ raw: String) -> String? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let id: String
        if input.hasPrefix("spotify:playlist:") {
            id = String(input.dropFirst("spotify:playlist:".count))
        } else {
            guard let url = URLComponents(string: input), url.scheme == "https",
                  url.host?.lowercased() == "open.spotify.com", url.user == nil, url.password == nil,
                  url.port == nil else { return nil }
            var parts = url.path.split(separator: "/")
            if parts.first?.hasPrefix("intl-") == true { parts.removeFirst() }
            guard parts.count == 2, parts[0] == "playlist" else { return nil }
            id = String(parts[1])
        }
        return id.utf8.count == 22 && id.range(of: "^[A-Za-z0-9]{22}$", options: .regularExpression) != nil ? id : nil
    }

    init?(link: String, name: String) {
        guard let id = Playlist.parse(link) else { return nil }
        self.id = id
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.name = String(clean.prefix(150))
    }

    init?(context: JSON) {
        guard let uri = context["uri"] as? String else { return nil }
        let data = context["decorations"] as? JSON
        let identity = data?["identity"] as? JSON
        self.init(link: uri, name: identity?["name"] as? String ?? "")
    }

    var title: String {
        if name.isEmpty { return "Playlist · " + id.suffix(6) }
        return name.count > 50 ? String(name.prefix(49)) + "…" : name
    }
}

final class PlaylistStore {
    private struct DataSet: Codable {
        var saved: [Playlist] = []
        var mixes: [Playlist] = []
        var recent: [Playlist] = []
        var hidden: Set<String> = []
    }
    private var data = DataSet()
    private let file: URL?
    private(set) var error = false
    private var unreadable = false

    init(file: URL? = nil) {
        self.file = file
        guard let url = file, fm.fileExists(atPath:url.path) else {return}
        do {
            data = try JSONDecoder().decode(DataSet.self, from: Data(contentsOf:url))
            var ids = Set<String>()
            func valid(_ p: Playlist) -> Bool { Playlist.parse(p.uri) == p.id && ids.insert(p.id).inserted }
            data.saved = data.saved.filter(valid)
            data.mixes = data.mixes.filter(valid)
            data.recent = Array(data.recent.filter(valid).prefix(8))
        } catch {
            self.error = true
            unreadable = true
        }
    }
    var saved: [Playlist] { data.saved }
    var mixes: [Playlist] { data.mixes }
    var recent: [Playlist] { data.recent }
    var all: [Playlist] { saved + mixes + recent }

    private func persist() {
        guard let url = file, !unreadable else { return }
        do {
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try JSONEncoder().encode(data).write(to:url,options:.atomic)
            self.error = false
        } catch { self.error = true }
    }
    func save(_ list: Playlist) {
        data.hidden.remove(list.id)
        data.saved.removeAll {$0.id == list.id}
        data.mixes.removeAll {$0.id == list.id}
        data.recent.removeAll {$0.id == list.id}
        data.saved.insert(list,at:0)
        persist()
    }
    func remove(_ id: String) {
        data.saved.removeAll {$0.id == id}
        data.mixes.removeAll {$0.id == id}
        data.recent.removeAll {$0.id == id}
        data.hidden.insert(id)
        persist()
    }
    func observe(_ p: Playlist) {
        guard !data.hidden.contains(p.id), !p.name.isEmpty else {return}
        if let i = data.saved.firstIndex(where:{$0.id == p.id}) {
            if data.saved[i].name.isEmpty { data.saved[i] = p; persist() }
            return
        }
        guard !data.mixes.contains(where:{$0.id == p.id}), data.recent.first != p else {return}
        data.recent.removeAll {$0.id == p.id}
        data.recent = [p] + Array(data.recent.prefix(7))
        persist()
    }
}

extension MenuApp {
    func playlistMenu() {
        let listMenu = NSMenu(title:"Playlists")
        listMenu.autoenablesItems = false
        let rootItem = add("Playlists","music.note.list")
        rootItem.isEnabled = true
        rootItem.submenu = listMenu
        let current = player.logged ? player.song.playlist : nil
        let canPlay = player.logged || desktopRunning
        if library.error { add("No se pudieron guardar o leer las listas",to:listMenu) }
        if !canPlay { add("Conectá Compás Mac desde Spotify",to:listMenu) }
        func group(_ title: String, _ entries: [Playlist], in parent:NSMenu) {
            guard !entries.isEmpty else {return}
            if parent.items.count > 0 {parent.addItem(.separator())}
            if #available(macOS 14, *), useSectionHeaders { parent.addItem(.sectionHeader(title:title)) } else { add(title,to:parent) }
            for entry in entries {
                let row = add(entry.title,"","playlist:"+entry.id,to:parent)
                row.toolTip = entry.name
                row.state = current?.id == entry.id ? .on : .off
                row.isEnabled = canPlay
            }
        }
        group("Guardadas en Compás",library.saved,in:listMenu)
        group("Recientes",library.recent,in:listMenu)
        if !library.mixes.isEmpty {
            let mixes = NSMenu()
            mixes.autoenablesItems = false
            let mixItem = add("Para vos","sparkles",to:listMenu)
            mixItem.isEnabled = true
            mixItem.submenu = mixes
            group("Mezclas de Spotify",library.mixes,in:mixes)
        }
        if !listMenu.items.isEmpty {listMenu.addItem(.separator())}
        if let active = current, !library.saved.contains(where:{$0.id == active.id}) {
            add("Guardar playlist actual","plus.circle","saveCurrent",to:listMenu)
        }
        add("Agregar por enlace…","link","addPlaylist",to:listMenu)
        if !library.all.isEmpty {
            let removeMenu = NSMenu()
            removeMenu.autoenablesItems = false
            let item = add("Quitar de Compás","minus.circle",to:listMenu)
            item.isEnabled = true
            item.submenu = removeMenu
            for list in library.all {add(list.title,"","removePlaylist:"+list.id,to:removeMenu)}
        }
    }

    func addByLink() {
        let sheet = NSAlert()
        sheet.messageText = "Agregar playlist a Compás"
        sheet.informativeText = "En Spotify, elegí Compartir → Copiar enlace de la playlist. Pegalo acá para guardarla en esta Mac."
        let link = NSTextField(frame:NSRect(x:0,y:34,width:330,height:24))
        link.placeholderString = "https://open.spotify.com/playlist/…"
        let name = NSTextField(frame:NSRect(x:0,y:0,width:330,height:24))
        name.placeholderString = "Nombre opcional"
        let fields = NSView(frame:NSRect(x:0,y:0,width:330,height:58))
        fields.addSubview(link)
        fields.addSubview(name)
        link.nextKeyView = name
        sheet.accessoryView = fields
        sheet.window.initialFirstResponder = link
        sheet.addButton(withTitle:"Guardar")
        sheet.addButton(withTitle:"Cancelar")
        MediaLaunch.application.activate(ignoringOtherApps: true)
        while modal(sheet)() == .alertFirstButtonReturn {
            guard var entry = Playlist(link:link.stringValue, name:name.stringValue) else {
                sheet.informativeText = "Usá un enlace de playlist de open.spotify.com o una URI spotify:playlist:. No se admiten canciones ni álbumes."
                continue
            }
            if entry.name.isEmpty, let known = library.all.first(where:{$0.id == entry.id}) {entry = known}
            library.save(entry)
            break
        }
    }
    func playPlaylist(_ list:Playlist) {
        if player.logged {
            player.send("play",["uri":list.uri])
        } else if desktopRunning {
            desktop("play track \"\(list.uri)\"")
        } else {
            alert("Conectá Compás Mac","Seleccioná Compás Mac en los dispositivos de Spotify y volvé a elegir la playlist.")
        }
    }
}
