import AppKit
import MediaPlayer
import ServiceManagement

final class FakeSocket: PlaybackSocket {
    var command = JSON()
    var commands = [JSON]()
    var receiver: ((Result<URLSessionWebSocketTask.Message, Error>) -> Void)?
    var error: Error?
    var resumed = false
    var cancelled = false
    func resume() { resumed = true }
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        cancelled = true
        receiver = nil
    }
    func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void)
    {
        guard case .string(let text) = message else { fatalError("Expected JSON") }
        command = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! JSON
        commands.append(command)
        completionHandler(error)
    }
    func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)
    {
        receiver = completionHandler
    }
}

let failure = URLError(.notConnectedToInternet)
final class FakeLogin: LoginService {
    static var settingsOpened = 0
    static func openSystemSettingsLoginItems() { settingsOpened += 1 }
    var afterRegistration = SMAppService.Status.enabled
    var status = SMAppService.Status.notRegistered
    var failing = false
    func register() throws {
        if failing { throw failure }
        status = afterRegistration
    }
    func unregister() throws {
        if failing { throw failure }
        status = .notRegistered
    }
}

final class FakeHTTP: URLProtocol {
    static var reply: (URLRequest) -> (Int, Data) = { _ in fatalError("Unexpected request") }
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeHTTP.self]
        return URLSession(configuration: config)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (code, data) = Self.reply(request)
        guard code != 0 else {
            client!.urlProtocol(self, didFailWithError: failure)
            return
        }
        let response =
            code < 0
            ? URLResponse()
            : HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: data)
        client!.urlProtocolDidFinishLoading(self)
    }
}

@MainActor func eventually(_ label: String, _ condition: () -> Bool) async {
    for _ in 0..<600 {
        if condition() { return }
        try! await Task.sleep(nanoseconds: 10_000_000)
    }
    fatalError("Timed out: " + label)
}

let fakeLogin = FakeLogin()
var secrets: [String: Data] = [:]
func isolate() {
    let id = "test.compas." + UUID().uuidString
    let path = realpath(fm.temporaryDirectory.path, nil)!
    defer { free(path) }
    home = URL(fileURLWithPath: String(cString: path)).appendingPathComponent(id)
    MediaLaunch.defaults = UserDefaults(suiteName: id)!
    MediaLaunch.appID = id
    MediaLaunch.service = fakeLogin
    MediaLaunch.application = systemSpy
    MediaLaunch.workspace = systemSpy
    func account(_ dict: CFDictionary) -> String { (dict as NSDictionary)[kSecAttrAccount] as! String }
    func data(_ dict: CFDictionary) -> Data { (dict as NSDictionary)[kSecValueData] as! Data }
    Vault.copyMatching = { query, result in
        guard let value = secrets[account(query)] else { return errSecItemNotFound }
        result?.pointee = value as CFData
        return errSecSuccess
    }
    Vault.add = { query, _ in
        secrets[account(query)] = data(query)
        return errSecSuccess
    }
    Vault.update = { query, fields in
        guard secrets[account(query)] != nil else { return errSecItemNotFound }
        secrets[account(query)] = data(fields)
        return errSecSuccess
    }
    Vault.delete = { query in
        secrets[account(query)] = nil
        return errSecSuccess
    }
    CoverView.session = FakeHTTP.session()
}
extension MenuApp {
    func isolateUI() {
        shortcutKey = 80
        desktopApps = { _ in [] }
        modal = { _ in { .alertSecondButtonReturn } }
        click = { _ in { _ in } }
    }
    @MainActor func select(_ action: String) {
        let item = NSMenuItem()
        item.representedObject = action
        handle(item)
    }
}

@main struct Tests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        isolate()
        if CommandLine.arguments.contains("--enable-media-launch") {
            Compas.main()
            fatalError("Expected CLI exit")
        }
        defer {
            try? fm.removeItem(at: home)
            MediaLaunch.defaults.removePersistentDomain(forName: MediaLaunch.appID)
        }
        regressionTests()
        try await playlistTests()
        try await searchTests()
        try await playerTests()
        try await systemTests()
        print("All Compás tests passed")
    }
}
