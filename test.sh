#!/bin/zsh
set -eu
cd "${0:A:h}"
tmp="$(mktemp -d)"
trap '/bin/rm -rf "$tmp"' EXIT
sed -e '/^umask(/,$d' -e '/^    func send(_ command:String/i\
    var capturedCommand: JSON = [:]
' -e 's/        ws?.send(.string/        capturedCommand = (try? JSONSerialization.jsonObject(with:data) as? JSON) ?? [:]; ws?.send(.string/' main.swift > "$tmp/main.swift"
cat >> "$tmp/main.swift" <<'SWIFT'
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let controller = MenuApp()
let player = controller.player
func entries()->[String] {
    controller.menuNeedsUpdate(controller.menu)
    return controller.menu.items.map{$0.title}
}
precondition(entries().contains("Conectar Soloist…"))
player.event(["type":"auth_state","logged_in":true,"is_active":true])
player.event(["type":"playback_state","status":"playing","volume":60,"is_active":true,
              "item":["decorations":["identity":["name":"Prueba"],"creators":[["entity":["decorations":["identity":["name":"Artista"]]]]]]]])
let controls = entries()
for label in ["Prueba","Artista","Pausar","Anterior","Siguiente","Volumen · 60 %","Activar aleatorio"] {precondition(controls.contains(label))}
precondition(controller.menu.items.first(where:{$0.title.hasPrefix("Volumen")})?.submenu?.items.count == 11)
player.event(["type":"playback_state","status":"paused","options":["shuffle":true]])
let paused = entries()
precondition(paused.contains("Reproducir") && paused.contains("Desactivar aleatorio"))
player.event(["type":"auth_state","logged_in":false])
precondition(!entries().contains("Prueba"))
let sample = "1234567890abcdefghijkl"
let uri = "spotify:playlist:" + sample
let link = "https://open.spotify.com/intl-es/playlist/" + sample + "?si=omit"
let p = Playlist(link:link, name:"  Con   espacios ")!
precondition(p.uri == uri && p.name == "Con espacios")
for bad in ["spotify:album:"+sample, "spotify:playlist:x", "https://open.spotify.com.evil.com/playlist/"+sample, "https://open.spotify.com/track/"+sample, uri+"\""] {
    precondition(Playlist.parse(bad) == nil)
}
let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer {try? fm.removeItem(at:tmp)}
controller.library = PlaylistStore(file:tmp)
controller.library.observe(p)
controller.library.observe(p)
precondition(controller.library.recent.count == 1)
player.event(["type":"auth_state","logged_in":true,"is_active":true])
player.event(["type":"playback_state","status":"paused","context":["uri":uri,"decorations":["identity":["name":p.name]]]])
func playlists() -> NSMenu {
    _ = entries()
    return controller.menu.items.first{$0.title == "Playlists"}!.submenu!
}
let pm = playlists()
let choice = pm.items.first(where:{$0.title==p.name})!
precondition(choice.state == .on && choice.isEnabled)
pm.performActionForItem(at:pm.index(of:choice))
precondition(player.capturedCommand["command"] as? String == "play")
precondition(player.capturedCommand["uri"] as? String == uri)
precondition(player.capturedCommand["type"] as? String == "command")
print("Selección desde el menú y comando de reproducción con URI correcta OK")
controller.handle(pm.items.first(where:{$0.representedObject as? String == "saveCurrent"})!)
precondition(controller.library.recent.isEmpty && PlaylistStore(file:tmp).saved == [p])
let remove = playlists().items.first(where:{$0.title=="Quitar de Compás"})!.submenu!
controller.handle(remove.items.first!)
controller.library.observe(p)
precondition(PlaylistStore(file:tmp).all.isEmpty)
controller.library.save(p)
player.event(["type":"playback_state","status":"playing","context":["uri":"spotify:album:"+sample]])
precondition(player.song.playlist == nil && playlists().items.first(where:{$0.title==p.name})?.state == .off)
print("Enlaces, validación, persistencia, recientes, selección, guardado y eliminación local OK")
print("Menú, metadatos, reproducción, pausa, volumen, aleatorio y desconexión OK")
SWIFT
swiftc -swift-version 5 -target arm64-apple-macos13.0 "$tmp/main.swift" Playlists.swift -o "$tmp/test"
"$tmp/test"
