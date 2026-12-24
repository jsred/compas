import AppKit
import ServiceManagement

protocol ApplicationActions {
    func run()
    func activate(ignoringOtherApps flag: Bool)
    func terminate(_ sender: Any?)
}
extension NSApplication: ApplicationActions {}

protocol WorkspaceActions {
    func open(_ url: URL) -> Bool
    func urlForApplication(withBundleIdentifier identifier: String) -> URL?
    func openApplication(at url: URL, configuration: NSWorkspace.OpenConfiguration,
                         completionHandler: (@Sendable (NSRunningApplication?, Error?) -> Void)?)
}
extension NSWorkspace: WorkspaceActions {}

protocol LoginService {
    static func openSystemSettingsLoginItems()
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}
extension SMAppService: LoginService {}

enum MediaLaunch {
    static var application: ApplicationActions = NSApplication.shared
    static var workspace: WorkspaceActions = NSWorkspace.shared
    static var defaults = UserDefaults.standard
    static let notifications = DistributedNotificationCenter.default()
    static var appID = "local.julian.compasmusica"
    static let helperID = appID + ".media-launcher"
    static let query = Notification.Name(helperID + ".query")
    static let state = Notification.Name(helperID + ".state")
    static var service: LoginService = SMAppService.loginItem(identifier: helperID)
    static let showMenu = Notification.Name(helperID + ".showMenu")
}

#if !MEDIA_LAUNCHER
extension MenuApp {
    func setupMediaLaunch() {
        let center = MediaLaunch.notifications
        center.addObserver(self, selector: #selector(publishMediaState), name: MediaLaunch.query, object: nil)
        center.addObserver(self, selector: #selector(showMediaMenu), name: MediaLaunch.showMenu, object: nil)
        if arguments.contains("--show-media-menu") {
            DispatchQueue.main.async { self.showMediaMenu() }
        }
    }

    @objc func showMediaMenu() {
        guard !menuIsOpen else { return }
        MediaLaunch.application.activate(ignoringOtherApps: true)
        if let button = bar.button { click(button)(nil) }
    }

    @objc func publishMediaState() {
        MediaLaunch.notifications.postNotificationName(
            MediaLaunch.state, object: mediaControls.registered ? "active" : "idle",
            userInfo: nil, deliverImmediately: true)
    }

    func toggleMediaLaunch() {
        toggleLoginService(MediaLaunch.service, errorTitle: "No se pudo cambiar el inicio con teclas multimedia")
    }

    func toggleLoginService(_ service: LoginService, errorTitle: String) {
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: type(of: service).openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { type(of: service).openSystemSettingsLoginItems() }
            }
        } catch {
            alert(errorTitle, error.localizedDescription)
        }
    }
}
#endif
