#!/bin/zsh
set -eu
cd "${0:A:h}"
tmp="$(mktemp -d)"
trap '/bin/rm -rf "$tmp"' EXIT
cat > "$tmp/Live.swift" <<'SWIFT'
import AppKit
@main struct Live {
@MainActor static func main() {
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let controller = MenuApp()
let player = controller.player
controller.library = PlaylistStore(file:root.appendingPathComponent("playlists.json"))
var checking = false
player.changed = {
    guard !checking, player.logged, player.song.active, !player.song.name.isEmpty else {return}
    controller.menuNeedsUpdate(controller.menu)
    guard let header = controller.nowPlaying, let url = player.song.cover else {fatalError("Sin portada")}
    precondition(header.playPause.title == (player.song.playing ? "Pausar" : "Reproducir"))
    for button in [header.previous, header.playPause, header.next] {
        precondition(button.target === controller && button.action != nil && button.image != nil && button.isEnabled)
    }
    if player.song.trackURI?.hasPrefix("spotify:track:") == true {
        precondition(controller.radioItem?.isHidden == false && controller.radioItem?.isEnabled == true)
        print("OK. Radio disponible para la canción actual")
    }
    let volume = controller.menu.items.first{$0.title.hasPrefix("Volumen")}!.submenu!
    precondition(volume.items.count == 11)
    let lists = controller.menu.items.first{$0.title == "Playlists"}!.submenu!
    precondition(!controller.library.error && !controller.library.saved.isEmpty)
    if let selected = player.song.playlist,controller.library.saved.contains(where:{$0.id == selected.id}) {
        precondition(lists.items.contains{$0.state == .on && $0.representedObject as? String == "playlist:"+selected.id})
    }
    print("Listas disponibles:",controller.library.all.count)
    print("OK. Metadatos reales de Spotify y comandos del menú. Volumen \(player.song.volume) %, reproduciendo \(player.song.playing)")
    checking = true
    precondition(header.cover.source == url && header.title.stringValue == player.song.name)
    let placeholder = header.cover.image
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
        guard header.cover.image != nil, header.cover.image !== placeholder else {return}
        timer.invalidate()
        print("OK. Portada real descargada y visible en el encabezado del menú")
        MainActor.assumeIsolated { player.unplug() }
        exit(0)
    }
}
precondition(player.attach())
DispatchQueue.main.asyncAfter(deadline:.now()+12){exit(1)}
RunLoop.main.run()
}
}
SWIFT
sdk=$(./sparkle.sh)
swiftc -D TESTING -parse-as-library -swift-version 5 -target arm64-apple-macos13.0 main.swift "$tmp/Live.swift" Playlists.swift Artwork.swift Spotify.swift Search.swift MediaControls.swift MediaLaunch.swift Updates.swift -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker "$sdk" -o "$tmp/test"
"$tmp/test"
