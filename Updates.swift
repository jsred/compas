import AppKit
import Sparkle

// Se crea al pulsar el botón. Abrir la app o desplegar el menú no consulta GitHub.
final class AppUpdates: NSObject, SPUUpdaterDelegate {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "local"
    }

    private(set) var available: String?
    private(set) var checking = false
    private(set) var relaunching = false
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)

    func check(from app: MenuApp) {
        guard !checking, !app.updating else { return }
        guard let path = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: path) else {
            app.alert("No se pudo buscar una actualización", "Falta la dirección de las versiones de Compás.")
            return
        }
        // Antes de la primera publicación GitHub responde 404 en lugar de un catálogo vacío.
        checking = true
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: request) { [weak self, weak app] _, response, error in
            DispatchQueue.main.async {
                guard let self, let app else { return }
                self.checking = false
                let code = (response as? HTTPURLResponse)?.statusCode
                if code == 404 {
                    self.available = nil
                    app.alert("Compás " + Self.version, "Todavía no hay una versión publicada con actualizaciones en GitHub.")
                } else if let error {
                    app.alert("No se pudo consultar GitHub", error.localizedDescription)
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    self.controller.checkForUpdates(nil)
                }
            }
        }.resume()
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        available = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        available = nil
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        relaunching = true
        // Registrar de nuevo el auxiliar firmado sólo si ya estaba habilitado.
        if MediaLaunch.service.status == .enabled {
            do {
                try MediaLaunch.service.unregister()
                UserDefaults.standard.set(true, forKey: "restoreMediaLauncher")
            } catch {
                NSLog("Compás no pudo desregistrar el auxiliar: %@", error.localizedDescription)
            }
        }
    }
}
