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
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 10
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    private var task: URLSessionDataTask?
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
    let cover = CoverView(frame: NSRect(x: 14, y: 9, width: 80, height: 80))
    let title = NSTextField(labelWithString: "")
    let artist = NSTextField(labelWithString: "")
    let status = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 316, height: 98))
        addSubview(cover)
        for (field, y, size, weight) in [(status, 63, 11, NSFont.Weight.medium),
                                         (title, 40, 14, .semibold), (artist, 20, 13, .regular)] {
            field.frame = NSRect(x: 106, y: y, width: 198, height: 19)
            field.font = .systemFont(ofSize: CGFloat(size), weight: weight)
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            field.textColor = field === title ? .labelColor : .secondaryLabelColor
            addSubview(field)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ song: Song) {
        title.stringValue = song.name.isEmpty ? "Compás" : song.name
        artist.stringValue = song.artist
        status.stringValue = song.name.isEmpty ? "Spotify" : (song.playing ? "Reproduciendo" : "En pausa")
        toolTip = [song.name, song.artist].filter { !$0.isEmpty }.joined(separator: " — ")
        cover.show(song.cover)
    }
}
