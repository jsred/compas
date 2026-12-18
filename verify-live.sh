#!/bin/zsh
set -eu
cd "${0:A:h}"
tmp="$(mktemp -d)"
trap '/bin/rm -rf "$tmp"' EXIT
sed '/^umask(/,$d' main.swift > "$tmp/main.swift"
cat >> "$tmp/main.swift" <<'SWIFT'
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let controller = MenuApp()
let player = controller.player
controller.library = PlaylistStore(file:root.appendingPathComponent("playlists.json"))
player.changed = {
    guard player.logged, player.song.active, !player.song.name.isEmpty else {return}
    controller.menuNeedsUpdate(controller.menu)
    let commands = controller.menu.items.compactMap{$0.representedObject as? String}
    precondition(commands.contains("skip_next") && commands.contains("skip_prev") && commands.contains(player.song.playing ? "pause":"play"))
    let volume = controller.menu.items.first{$0.title.hasPrefix("Volumen")}!.submenu!
    precondition(volume.items.count == 11)
    let lists = controller.menu.items.first{$0.title == "Playlists"}!.submenu!
    precondition(!controller.library.error && !controller.library.saved.isEmpty)
    if let selected = player.song.playlist,controller.library.saved.contains(where:{$0.id == selected.id}) {
        precondition(lists.items.contains{$0.state == .on && $0.representedObject as? String == "playlist:"+selected.id})
    }
    print("Listas disponibles:",controller.library.all.count)
    print("OK. Metadatos reales de Spotify y comandos del menú. Volumen \(player.song.volume) %, reproduciendo \(player.song.playing)")
    player.unplug()
    exit(0)
}
precondition(player.attach())
DispatchQueue.main.asyncAfter(deadline:.now()+5){exit(1)}
RunLoop.main.run()
SWIFT
swiftc -swift-version 5 -target arm64-apple-macos13.0 "$tmp/main.swift" Playlists.swift -o "$tmp/test"
"$tmp/test"
