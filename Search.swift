import AppKit
import Carbon.HIToolbox

// Sólo se registra esta combinación. No hace falta observar otras teclas del sistema.
final class SearchShortcut {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    static var register = RegisterEventHotKey
    static let defaultKey = UInt32(kVK_ANSI_F)
    init?(keyCode: UInt32, _ action: @escaping () -> Void) {
        self.action = action
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let id = EventHotKeyID(signature: 0x436D7073, id: 1)
        guard Self.register(keyCode, UInt32(controlKey | optionKey), id, target, 0, &key) == noErr,
              InstallEventHandler(target, Self.handleEvent, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr else { return nil }
    }
    static let handleEvent: EventHandlerUPP = { _, event, context in
        guard let context, let event else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          nil, MemoryLayout.size(ofValue: id), nil, &id)
        guard id.signature == 0x436D7073 else { return OSStatus(eventNotHandledErr) }
        Unmanaged<SearchShortcut>.fromOpaque(context).takeUnretainedValue().action()
        return noErr
    }
    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

final class ResultCell: NSTableCellView {
    let cover = CoverView()
    let name = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(cover)
        for field in [name, detail] {
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            addSubview(field)
        }
        name.font = .systemFont(ofSize: 13, weight: .medium)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
    }
    required init?(coder: NSCoder) { return nil }
    override func layout() {
        super.layout()
        cover.frame = NSRect(x: 6, y: 4, width: 38, height: 38)
        let width = max(0, bounds.width - 64)
        name.frame = NSRect(x: 54, y: detail.stringValue.isEmpty ? 14 : 23, width: width, height: 18)
        detail.frame = NSRect(x: 54, y: 5, width: width, height: 17)
    }
    func display(_ hit: SearchHit) {
        name.stringValue = hit.title
        detail.stringValue = hit.detail
        cover.show(hit.image)
        needsLayout = true
    }
}

@MainActor
final class SearchPanel: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private unowned let app: MenuApp
    var spotify = Spotify()
    var sheet = NSAlert.beginSheetModal(for:completionHandler:)
    var pasteboard = NSPasteboard.general
    var present = NSWindow.makeKeyAndOrderFront
    private let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 484),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let field = NSSearchField(frame: NSRect(x: 16, y: 434, width: 508, height: 32))
    let table = NSTableView()
    let status = NSTextField(wrappingLabelWithString: "")
    private let account = NSButton()
    private let empty = NSView(frame: NSRect(x: 20, y: 150, width: 500, height: 200))
    let hint = NSTextField(labelWithString: "")
    private let help = NSTextField(wrappingLabelWithString: "")
    private(set) var pending: Task<Void, Never>?
    private var busy = false
    private enum Row { case heading(String), item(SearchHit) }
    private var rows: [Row] = []

    init(app: MenuApp) {
        self.app = app
        super.init()
        window.title = "Buscar en Spotify"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        field.controlSize = .large
        field.font = .systemFont(ofSize: 16)
        field.placeholderString = "Canciones, artistas, álbumes o playlists"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        window.contentView?.addSubview(field)
        let scroll = NSScrollView(frame: NSRect(x: 12, y: 56, width: 516, height: 368))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.style = .plain
        table.backgroundColor = .clear
        table.headerView = nil
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.allowsColumnResizing = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let column = NSTableColumn(identifier: .init("result"))
        column.width = scroll.contentSize.width
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        window.contentView?.addSubview(scroll)
        let symbol = NSImageView(frame: NSRect(x: 226, y: 141, width: 48, height: 48))
        symbol.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        symbol.imageScaling = .scaleProportionallyUpOrDown
        symbol.contentTintColor = .secondaryLabelColor
        empty.addSubview(symbol)
        hint.frame = NSRect(x: 0, y: 103, width: 500, height: 25)
        hint.font = .systemFont(ofSize: 18, weight: .semibold)
        hint.alignment = .center
        empty.addSubview(hint)
        help.frame = NSRect(x: 60, y: 50, width: 380, height: 48)
        help.alignment = .center
        help.textColor = .secondaryLabelColor
        empty.addSubview(help)
        window.contentView?.addSubview(empty)
        status.frame = NSRect(x: 18, y: 7, width: 360, height: 40)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        window.contentView?.addSubview(status)
        account.frame = NSRect(x: 380, y: 13, width: 148, height: 32)
        account.bezelStyle = .rounded
        account.target = self
        account.action = #selector(configure)
        window.contentView?.addSubview(account)
        window.initialFirstResponder = field
    }
    func show() {
        MediaLaunch.application.activate(ignoringOtherApps: true)
        present(window)(nil)
        window.makeFirstResponder(field)
        field.selectText(nil)
        if !busy { update() }
    }
    func windowWillClose(_ notification: Notification) {
        pending?.cancel()
        replace([])
        field.stringValue = ""
    }
    private func replace(_ hits: [SearchHit]) {
        table.deselectAll(nil)
        rows.removeAll()
        var last: SearchHit.Kind?
        for hit in hits {
            if hit.kind != last { rows.append(.heading(hit.kind.heading)) }
            rows.append(.item(hit))
            last = hit.kind
        }
        table.reloadData()
        empty.isHidden = !hits.isEmpty
        if !hits.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
    }
    private func update() {
        pending?.cancel()
        replace([])
        account.title = spotify.connected ? "Cuenta…" : "Conectar Spotify…"
        account.frame.origin = spotify.connected ? NSPoint(x: 380, y: 13) : NSPoint(x: 196, y: 164)
        hint.stringValue = "Buscá en Spotify"
        help.stringValue = "Encontrá un tema, un artista, un álbum o una playlist y reproducilo con un clic."
        guard spotify.connected else {
            help.stringValue = "Para acceder al catálogo, vinculá una app del Dashboard de Spotify. Soloist ya se encarga de la reproducción."
            status.stringValue = ""
            return
        }
        let query = String(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        guard !query.isEmpty else {
            status.stringValue = "Escribí para buscar. Usá ↑ ↓ para elegir y ↩ para reproducir."
            return
        }
        hint.stringValue = "Buscando…"
        help.stringValue = ""
        status.stringValue = ""
        pending = Task {
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                let hits = try await spotify.search(query)
                try Task.checkCancellation()
                replace(hits)
                hint.stringValue = "Sin resultados"
                help.stringValue = "Probá con otro nombre."
                status.stringValue = hits.isEmpty ? "" :
                    "↑ ↓ Elegir    ↩ Reproducir    Esc Cerrar\nLos artistas se reproducen en el dispositivo activo."
            } catch {
                if !Task.isCancelled {
                    hint.stringValue = "No se pudo buscar"
                    help.stringValue = error.localizedDescription
                }
            }
        }
    }
    func controlTextDidChange(_ obj: Notification) { update() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            let step = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            var index = table.selectedRow + step
            while rows.indices.contains(index) {
                if case .item = rows[index] {
                    table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                    table.scrollRowToVisible(index)
                    break
                }
                index += step
            }
        case #selector(NSResponder.insertNewline(_:)): play(table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)): window.close()
        default: return false
        }
        return true
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .heading = rows[row] { return true }
        return false
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !self.tableView(tableView, isGroupRow: row)
    }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        self.tableView(tableView, isGroupRow: row) ? 26 : 46
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .heading(let text):
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label
        case .item(let hit):
            let id = NSUserInterfaceItemIdentifier("track")
            let cell = table.makeView(withIdentifier: id, owner: self) as? ResultCell ?? ResultCell(frame: .zero)
            cell.identifier = id
            cell.display(hit)
            return cell
        }
    }
    @objc func clicked() { play(table.clickedRow) }
    private func setBusy(_ value: Bool) {
        busy = value
        account.isEnabled = !value
        field.isEnabled = !value
        if !value { window.makeFirstResponder(field) }
    }
    private func play(_ index: Int) {
        guard !busy, rows.indices.contains(index), case .item(let hit) = rows[index] else { return }
        if app.player.logged && hit.kind != .artist {
            app.player.send("play", ["uri": hit.uri])
            window.close()
            return
        }
        setBusy(true)
        status.stringValue = "Iniciando reproducción…"
        pending = Task {
            defer { setBusy(false) }
            do {
                try await spotify.play(hit)
                window.close()
            } catch {
                if !Task.isCancelled { status.stringValue = error.localizedDescription }
            }
        }
    }
    @objc func configure() {
        let alert = NSAlert()
        alert.messageText = "Conectar el buscador a Spotify"
        alert.informativeText = """
        En el Dashboard de Spotify creá una app con Web API. Agregá esta dirección en Redirect URIs y guardá los cambios.

        Pegá abajo el Client ID de la app. No uses el Client Secret ni la clave de Soloist.
        """
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 98))
        let redirect = NSTextField(labelWithString: Spotify.redirect)
        redirect.isSelectable = true
        redirect.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        redirect.frame = NSRect(x: 0, y: 74, width: 350, height: 20)
        let dashboard = NSButton(title: "Abrir Dashboard ↗", target: self, action: #selector(openDashboard))
        dashboard.frame = NSRect(x: 0, y: 35, width: 165, height: 30)
        let copy = NSButton(title: "Copiar dirección", target: self, action: #selector(copyRedirect))
        copy.frame = NSRect(x: 176, y: 35, width: 156, height: 30)
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 350, height: 24))
        input.placeholderString = "Client ID"
        input.stringValue = spotify.clientID
        for view in [redirect, dashboard, copy, input] { box.addSubview(view) }
        alert.accessoryView = box
        alert.window.initialFirstResponder = input
        alert.addButton(withTitle: "Autorizar")
        alert.addButton(withTitle: "Cancelar")
        if spotify.connected { alert.addButton(withTitle: "Desconectar") }
        sheet(alert)(window) { [self] result in
            if result == .alertThirdButtonReturn {
                spotify.disconnect()
                update()
                return
            }
            guard result == .alertFirstButtonReturn else { return }
            let clientID = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            pending?.cancel()
            replace([])
            hint.stringValue = "Conectando a Spotify…"
            help.stringValue = ""
            setBusy(true)
            status.stringValue = "Esperando la autorización de Spotify…"
            pending = Task {
                defer { setBusy(false) }
                do {
                    try await spotify.connect(clientID: clientID, window: window)
                    update()
                } catch {
                    hint.stringValue = "No se pudo conectar"
                    help.stringValue = error.localizedDescription
                    status.stringValue = ""
                }
            }
        }
    }
    @objc func openDashboard() {
        _ = MediaLaunch.workspace.open(URL(string: "https://developer.spotify.com/dashboard")!)
    }
    @objc func copyRedirect() {
        pasteboard.clearContents()
        pasteboard.setString(Spotify.redirect, forType: .string)
    }
}
