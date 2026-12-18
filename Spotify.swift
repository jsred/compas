import AppKit
import AuthenticationServices
import CryptoKit
import Security

struct SearchHit {
    enum Kind: String, CaseIterable {
        case track, artist, album, playlist
        var heading: String {
            switch self {
            case .track: return "Canciones"
            case .artist: return "Artistas"
            case .album: return "Álbumes"
            case .playlist: return "Playlists"
            }
        }
    }
    let kind: Kind
    let uri: String
    let title: String
    let detail: String
    let image: URL?

    static func parse(_ response: JSON) -> [SearchHit] {
        Kind.allCases.flatMap { kind -> [SearchHit] in
            let group = response[kind.rawValue + "s"] as? JSON
            let items = group?["items"] as? [Any] ?? []
            return items.compactMap { entry -> SearchHit? in
                guard let item = entry as? JSON, item["is_playable"] as? Bool != false,
                      let title = item["name"] as? String, !title.isEmpty,
                      let uri = item["uri"] as? String,
                      uri.range(of: "^spotify:" + kind.rawValue + ":[A-Za-z0-9]{22}$", options: .regularExpression) != nil
                else { return nil }
                let owner = (item["owner"] as? JSON)?["display_name"] as? String
                let artists = (item["artists"] as? [JSON] ?? []).compactMap { $0["name"] as? String }
                let album = item["album"] as? JSON
                let images = (album ?? item)["images"] as? [JSON] ?? []
                let image = images.reversed().compactMap { CoverView.url($0["url"]) }.first
                return SearchHit(kind: kind, uri: uri, title: title,
                                 detail: owner ?? artists.joined(separator: ", "), image: image)
            }
        }
    }
}

struct SpotifyError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

@MainActor
final class Spotify: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let redirect = "compas-jsred://callback"
    var makeLogin = ASWebAuthenticationSession.init(url:callbackURLScheme:completionHandler:)
    var startLogin = ASWebAuthenticationSession.start
    private var session: ASWebAuthenticationSession?
    private weak var anchor: NSWindow?
    private var access = ""
    private var expires = Date.distantPast
    private var refreshTask: Task<String, Error>?
    private let http: URLSession
    private let account = "Spotify Web API"
    private var client: String { MediaLaunch.defaults.string(forKey: "spotifyClientID") ?? "" }
    var connected: Bool { !client.isEmpty }
    var clientID: String { client }
    init(http: URLSession = URLSession(configuration: .ephemeral)) {
        self.http = http
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? NSApp.keyWindow ?? NSWindow()
    }
    static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<48).map { _ in UInt8.random(in: 0...255, using: &generator) }).base64URL
    }
    static func challenge(_ verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }
    static func callback(_ url: URL?, state: String) throws -> String {
        guard let url, url.scheme == "compas-jsred", url.host == "callback",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty
        else { throw SpotifyError("No se autorizó el acceso a Spotify.") }
        return code
    }
    func connect(clientID: String, window: NSWindow) async throws {
        guard clientID.range(of: "^[A-Za-z0-9]{32}$", options: .regularExpression) != nil else {
            throw SpotifyError("Revisá el Client ID de tu app de Spotify.")
        }
        let state = Self.random(), verifier = Self.random()
        var auth = URLComponents(string: "https://accounts.spotify.com/authorize")!
        auth.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: Self.redirect), .init(name: "state", value: state),
            .init(name: "scope", value: "user-modify-playback-state"),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.challenge(verifier))
        ]
        anchor = window
        let code: String = try await withCheckedThrowingContinuation { continuation in
            let login = makeLogin(auth.url!, "compas-jsred") { url, _ in
                do { continuation.resume(returning: try Self.callback(url, state: state)) }
                catch { continuation.resume(throwing: error) }
            }
            session = login
            login.presentationContextProvider = self
            if !startLogin(login)() { continuation.resume(throwing: SpotifyError("No se pudo abrir Spotify.")) }
        }
        session = nil
        _ = try await token(["grant_type": "authorization_code", "client_id": clientID,
                             "code": code, "redirect_uri": Self.redirect, "code_verifier": verifier])
        MediaLaunch.defaults.set(clientID, forKey: "spotifyClientID")
    }
    func disconnect() {
        refreshTask?.cancel()
        refreshTask = nil
        access = ""
        expires = .distantPast
        MediaLaunch.defaults.removeObject(forKey: "spotifyClientID")
        Vault.remove(account: account)
    }
    private func token(_ fields: [String: String]) async throws -> String {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = fields.map { .init(name: $0.key, value: $0.value) }
        request.httpBody = body.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await http.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? JSON,
              let value = json["access_token"] as? String else {
            throw SpotifyError("No se pudo renovar el acceso. Volvé a conectar Spotify.")
        }
        if let refresh = json["refresh_token"] as? String {
            guard Vault.store(Data(refresh.utf8), account: account) else {
                throw SpotifyError("No se pudo guardar el acceso en el Llavero.")
            }
        } else if fields["refresh_token"] == nil {
            throw SpotifyError("Spotify no devolvió las credenciales necesarias.")
        }
        access = value
        expires = Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)
        return value
    }
    private func bearer() async throws -> String {
        if Date() < expires { return access }
        if let refreshTask { return try await refreshTask.value }
        guard connected, let stored = Vault.read(account: account) else {
            throw SpotifyError("Conectá el buscador a Spotify.")
        }
        let task = Task {
            try await token(["grant_type": "refresh_token", "client_id": client,
                             "refresh_token": String(decoding: stored, as: UTF8.self)])
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }
    private func perform(_ request: URLRequest, retry: Bool = true) async throws -> Data {
        var request = request
        let current = try await bearer()
        try Task.checkCancellation()
        request.setValue("Bearer " + current, forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200...299: return data
        case 401 where retry:
            if current == access { expires = .distantPast }
            return try await perform(request, retry: false)
        case 401: throw SpotifyError("Volvé a conectar Spotify.")
        case 403: throw SpotifyError("Spotify denegó el acceso. Revisá los permisos y tu suscripción Premium.")
        case 404: throw SpotifyError("Elegí Compás Mac en Dispositivos de Spotify y volvé a intentar.")
        case 429: throw SpotifyError("Demasiadas consultas. Esperá un momento antes de volver a buscar.")
        default: throw SpotifyError("Spotify no pudo completar la solicitud.")
        }
    }
    static func searchURL(_ query: String) -> URL {
        var url = URLComponents(string: "https://api.spotify.com/v1/search")!
        url.queryItems = [.init(name: "q", value: query),
                          .init(name: "type", value: "track,artist,album,playlist"),
                          .init(name: "limit", value: "5")]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return url.url!
    }
    func search(_ query: String) async throws -> [SearchHit] {
        let data = try await perform(URLRequest(url: Self.searchURL(query)))
        try Task.checkCancellation()
        return SearchHit.parse(try JSONSerialization.jsonObject(with: data) as? JSON ?? [:])
    }
    func play(_ hit: SearchHit) async throws {
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/play")!)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: JSON = hit.kind == .track ? ["uris": [hit.uri]] : ["context_uri": hit.uri]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await perform(request)
    }
}
