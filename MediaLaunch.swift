import AppKit
import ServiceManagement

enum MediaLaunch {
    static let appID = "local.julian.compasmusica"
    static let helperID = appID + ".media-launcher"
    static let query = Notification.Name(helperID + ".query")
    static let state = Notification.Name(helperID + ".state")
    static let service = SMAppService.loginItem(identifier: helperID)
    static let showMenu = Notification.Name(helperID + ".showMenu")
}

#if !MEDIA_LAUNCHER
extension MenuApp {
    func setupMediaLaunch() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(publishMediaState), name: MediaLaunch.query, object: nil)
        center.addObserver(self, selector: #selector(showMediaMenu), name: MediaLaunch.showMenu, object: nil)
        if CommandLine.arguments.contains("--show-media-menu") {
            DispatchQueue.main.async { self.showMediaMenu() }
        }
    }

    @objc func showMediaMenu() {
        guard !menuIsOpen else { return }
        NSApp.activate(ignoringOtherApps: true)
        bar.button?.performClick(nil)
    }

    @objc func publishMediaState() {
        DistributedNotificationCenter.default().postNotificationName(
            MediaLaunch.state, object: mediaControls.registered ? "active" : "idle",
            userInfo: nil, deliverImmediately: true)
    }

    func toggleMediaLaunch() {
        do {
            switch MediaLaunch.service.status {
            case .enabled: try MediaLaunch.service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try MediaLaunch.service.register()
                if MediaLaunch.service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            alert("No se pudo cambiar el inicio con teclas multimedia", error.localizedDescription)
        }
    }
}
#endif
