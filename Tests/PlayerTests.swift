import AppKit
import MediaPlayer

func writeEndpoint(_ pid: pid_t) throws {
    for (name, value) in ["soloist.pid": "\(pid)", "ws.addr": "127.0.0.1", "ws.port": "12345"] {
        try value.write(to: dataDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}
func tool(_ file: String, _ args: [String] = []) -> Process {
    process(URL(fileURLWithPath: file), args)
}

@MainActor func playerTests() async throws {
    let key = Data("example".utf8)
    let player = Player()
    let inactive = player.makeSocket(URL(string: "ws://127.0.0.1")!)
    inactive.cancel(with: .goingAway, reason: nil)
    let socket = FakeSocket()
    player.makeSocket = { url in
        precondition(url.absoluteString == "ws://127.0.0.1:12345")
        return socket
    }
    precondition(!player.attach())
    player.start(key)
    precondition(player.message.contains("iniciar"))
    player.send("invalid", ["volume": Double.nan])
    let stale = FakeSocket()
    player.receive(stale)
    stale.receiver?(.success(.string(#"{"type":"auth_state","logged_in":true}"#)))
    await Task.yield()
    precondition(!player.logged)
    player.makeProcess = { _, _ in tool("/bin/sh", ["-c", "read key; exit 1"]) }
    player.start(key)
    precondition(player.message.contains("clave"))
    var starts = 0
    player.makeProcess = { _, args in
        if args.first == "setup-api-key" {
            return tool("/bin/sh", ["-c", "read key; test \"$key\" = example"])
        }
        starts += 1
        return tool("/bin/sleep", ["20"])
    }
    player.start(key)
    precondition(player.child?.isRunning == true)
    try writeEndpoint(player.child!.processIdentifier)
    await eventually("connect") { socket.resumed }
    socket.receiver?(.success(.string(#"{"type":"auth_state","logged_in":true}"#)))
    await eventually("auth") { player.logged }
    precondition(socket.command["command"] as? String == "get_state")
    player.event(["type": "track_changed"])
    player.event(["type": "unknown"])
    player.event(["type": "error"])
    precondition(player.message.contains("Spotify"))
    socket.error = failure
    player.send("pause")
    await eventually("failed send") { player.message.contains("enviar") }
    socket.receiver?(.failure(failure))
    await eventually("failed connection") { player.ws == nil }
    await eventually("reconnect") { player.ws != nil }
    player.start(key)
    await eventually("replacement") { starts == 2 }
    player.connect(player.child!, 61)
    await eventually("timeout") { player.child == nil }
    player.start(key)
    player.stop()
    await eventually("shutdown") { player.child == nil }

    let outdated = Player()
    outdated.makeProcess = { _, args in
        args.first == "setup-api-key" ? tool("/bin/sh", ["-c", "read key"]) : tool("/bin/sh", ["-c", "exit 10"])
    }
    outdated.start(key)
    await eventually("old binary") { outdated.message.contains("Actualizá") }
    outdated.start(key)
    let detached = outdated.child!
    outdated.child = nil
    await eventually("stale termination") { !detached.isRunning }
    // The executable and pid file both point into this run's private directory.
    try fm.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: binary)
    let other = Player()
    other.makeSocket = { _ in socket }
    let sleeper = process(binary, ["20"])
    try sleeper.run()
    defer { if sleeper.isRunning { sleeper.terminate() } }
    try writeEndpoint(sleeper.processIdentifier)
    precondition(other.attach())
    other.waitForExit(key, 51)
    precondition(other.message.contains("activo"))
    other.waitForExit(key, 0)
    other.stop()
    await eventually("attached process stopped") { !sleeper.isRunning }
    let another = process(binary, ["20"])
    try another.run()
    defer { if another.isRunning { another.terminate() } }
    try writeEndpoint(another.processIdentifier)
    let controller = MenuApp()
    controller.isolateUI()
    controller.player.makeSocket = { _ in socket }
    controller.appUpdates.controller = SystemSpy()
    controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    precondition(controller.hasKey)
    controller.menuNeedsUpdate(controller.menu)
    let options = controller.menu.items.first { $0.title == "Opciones" }!.submenu!
    precondition(options.items.contains { $0.title == "Actualizar Soloist" })
    socket.receiver?(.failure(failure))
    await eventually("reconnect pending") { controller.player.ws == nil }
    another.terminate()
    await eventually("lost attached process") { controller.player.message.contains("Reinicialo") }
    let third = process(binary, ["20"])
    try third.run()
    defer { if third.isRunning { third.terminate() } }
    try writeEndpoint(third.processIdentifier)
    let last = Player()
    last.makeSocket = { _ in socket }
    precondition(last.attach())
    last.makeProcess = { _, _ in tool("/bin/sh", ["-c", "read key; exit 1"]) }
    socket.receiver?(.failure(failure))
    await eventually("disconnected") { last.ws == nil }
    last.start(key)
    await eventually("restart setup") { last.message.contains("clave") }
    try fm.removeItem(at: binary)
    controller.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    print("Player lifecycle, timeouts, socket events and reconnection OK")
}
