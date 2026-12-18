import AppKit
import ImageIO

// Las descargas son efímeras. Sólo guardamos miniaturas decodificadas en memoria.
final class CoverView: NSImageView {
    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 6 * 1024 * 1024
        return cache
    }()
    static var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 10
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    private(set) var task: URLSessionDataTask?
    private(set) var source: URL?
    deinit { task?.cancel() }

    static func url(_ value: Any?) -> URL? {
        guard let raw = value as? String, let url = URL(string: raw),
              url.scheme == "https", let host = url.host?.lowercased(),
              host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com"),
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }

    static func soloist(_ decorations: JSON) -> URL? {
        let parent = (decorations["parent"] as? JSON)?["entity"] as? JSON
        for data in [decorations, parent?["decorations"] as? JSON ?? [:]] {
            let images = (data["visual_identity"] as? JSON)?["cover"] as? [JSON] ?? []
            for size in ["default", "large", "small", "xlarge"] {
                if let url = url(images.first { $0["size"] as? String == size }?["url"]) { return url }
            }
            if let url = url(images.first?["url"]) { return url }
        }
        return nil
    }

    func show(_ url: URL?) {
        if source == url && task != nil { return }
        task?.cancel()
        task = nil
        source = url
        imageScaling = .scaleProportionallyUpOrDown
        image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        contentTintColor = .tertiaryLabelColor
        guard let url else { return }
        if let cached = Self.cache.object(forKey: url as NSURL) {
            contentTintColor = nil
            image = cached
            return
        }
        task = Self.session.dataTask(with: url) { [weak self] data, response, error in
            let thumbnail: CGImage? = {
                guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
                      let data, data.count < 5000000,
                      let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 176, kCGImageSourceShouldCacheImmediately: true]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }()
            DispatchQueue.main.async {
                guard let self, self.source == url else { return }
                self.task = nil
                guard let thumbnail else { return }
                let image = NSImage(cgImage: thumbnail, size: .zero)
                Self.cache.setObject(image, forKey: url as NSURL, cost: thumbnail.bytesPerRow * thumbnail.height)
                self.contentTintColor = nil
                self.image = image
            }
        }
        task?.resume()
    }
}

final class NowPlayingView: NSView {
    let cover = CoverView(frame: NSRect(x: 16, y: 96, width: 80, height: 80))
    let title = NSTextField(labelWithString: "")
    let artist = NSTextField(labelWithString: "")
    let status = NSTextField(labelWithString: "")
    let shuffle = NSButton()
    let previous = NSButton()
    let playPause = NSButton()
    let next = NSButton()
    let repeatButton = NSButton()
    let speaker = NSButton()
    let volume = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
    let percentage = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 188))
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 10
        cover.layer?.cornerCurve = .continuous
        cover.layer?.masksToBounds = true
        cover.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        addSubview(cover)
        for (field, y, size, weight) in [(status, 154, 11, NSFont.Weight.medium),
                                         (title, 129, 15, .semibold), (artist, 108, 13, .regular)] {
            field.frame = NSRect(x: 110, y: y, width: 194, height: 20)
            field.autoresizingMask = .width
            field.font = .systemFont(ofSize: CGFloat(size), weight: weight)
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            field.textColor = field === title ? .labelColor : .secondaryLabelColor
            addSubview(field)
        }

        for button in [shuffle, previous, playPause, next, repeatButton] {
            button.isBordered = false
            button.contentTintColor = .labelColor
            addSubview(button)
        }
        shuffle.setButtonType(.pushOnPushOff)
        repeatButton.setButtonType(.pushOnPushOff)
        configure(previous, "backward.fill", "Anterior", 17)
        configure(next, "forward.fill", "Siguiente", 17)
        configure(shuffle, "shuffle", "Aleatorio", 15)

        speaker.frame = NSRect(x: 14, y: 6, width: 36, height: 32)
        speaker.isBordered = false
        speaker.contentTintColor = .secondaryLabelColor
        addSubview(speaker)
        volume.frame = NSRect(x: 52, y: 10, width: 200, height: 24)
        volume.autoresizingMask = .width
        volume.isContinuous = true
        volume.setAccessibilityLabel("Volumen")
        addSubview(volume)
        percentage.frame = NSRect(x: 256, y: 13, width: 44, height: 18)
        percentage.autoresizingMask = .minXMargin
        percentage.alignment = .right
        percentage.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        percentage.textColor = .secondaryLabelColor
        addSubview(percentage)
    }

    override func layout() {
        super.layout()
        let step = (bounds.width - 80) / 4
        for (index, button) in [shuffle, previous, playPause, next, repeatButton].enumerated() {
            button.frame = NSRect(x: 16 + CGFloat(index) * step, y: 38, width: 48, height: 48)
        }
    }

    private func configure(_ button: NSButton, _ symbol: String, _ label: String, _ size: CGFloat) {
        button.title = label
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(label)
        button.toolTip = label
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold))
    }

    required init?(coder: NSCoder) { return nil }

    func showVolume(_ level: Int) {
        volume.integerValue = level
        percentage.stringValue = "\(level) %"
        volume.setAccessibilityValueDescription(percentage.stringValue)
        let symbol = level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
        configure(speaker, symbol, level == 0 ? "Restaurar volumen" : "Silenciar", 13)
    }

    func update(_ song: Song) {
        if !volume.isHighlighted { showVolume(song.volume) }
        title.stringValue = song.name.isEmpty ? "Compás" : song.name
        artist.stringValue = song.artist
        status.stringValue = song.name.isEmpty ? "Spotify" : (song.playing ? "Reproduciendo" : "En pausa")
        if let context = song.contextURI, context.hasPrefix("spotify:station:") {
            status.stringValue = context.hasPrefix("spotify:station:artist:") ? "Radio del artista" : "Radio de la canción"
            if !song.playing { status.stringValue += " · En pausa" }
        }
        configure(playPause, song.playing ? "pause.circle.fill" : "play.circle.fill",
                  song.playing ? "Pausar" : "Reproducir", 35)
        shuffle.state = song.shuffle ? .on : .off
        shuffle.contentTintColor = song.shuffle ? .controlAccentColor : .secondaryLabelColor
        shuffle.isEnabled = song.canShuffle
        shuffle.toolTip = song.canShuffle ? "Alternar reproducción aleatoria" : "Spotify no permite aleatorio en esta reproducción."
        repeatButton.state = song.repeatMode == .off ? .off : .on
        repeatButton.isEnabled = song.canRepeat
        repeatButton.contentTintColor = song.repeatMode == .off ? .secondaryLabelColor : .controlAccentColor
        switch song.repeatMode {
        case .off: configure(repeatButton, "repeat", "Repetir", 15)
        case .context: configure(repeatButton, "repeat", "Repetir todo", 15)
        case .track: configure(repeatButton, "repeat.1", "Repetir una", 15)
        }
        repeatButton.toolTip = song.canRepeat ? repeatButton.title : "Spotify no permite repetir en esta reproducción."
        toolTip = [song.name, song.artist].filter { !$0.isEmpty }.joined(separator: " — ")
        cover.show(song.cover)
    }
}
