import AppKit
import CoreAudio
import MediaPlayer

// El auxiliar se anuncia una sola vez, cuando la salida queda libre. A partir de
// ahí macOS elige el reproductor y vuelve a esta sesión si el otro se cierra.
final class Launcher: NSObject, NSApplicationDelegate {
    var getProperty = AudioObjectGetPropertyData
    var applications = NSRunningApplication.runningApplications(withBundleIdentifier:)
    var bundleURL = Bundle.main.bundleURL
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var output = AudioObjectID(kAudioObjectUnknown)
    private var pending: DispatchWorkItem?
    private var waitingForPlayer = false
    private var ready = false
    private var lastRequest = Date.distantPast
    lazy var deviceChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.watchOutput() }
    lazy var audioChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.schedule() }

    private func address(_ key: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
    private func read(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> UInt32? {
        var property = address(key)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        guard getProperty(id, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(playerChanged),
                                                             name: MediaLaunch.state, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(closed),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        var key = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(system, &key, .main, deviceChanged)
        watchOutput()
    }
    private func watchOutput() {
        guard !ready else { return }
        var key = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        if output != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(output, &key, .main, audioChanged)
        }
        output = read(system, kAudioHardwarePropertyDefaultOutputDevice) ?? AudioObjectID(kAudioObjectUnknown)
        if output != kAudioObjectUnknown {
            AudioObjectAddPropertyListenerBlock(output, &key, .main, audioChanged)
        }
        schedule()
    }
    private var compasRunning: Bool {
        !applications(MediaLaunch.appID).isEmpty
    }
    private func schedule() {
        guard !ready else { return }
        pending?.cancel()
        waitingForPlayer = false
        let check = DispatchWorkItem { [weak self] in
            guard let self, self.isQuiet else { return }
            if self.compasRunning {
                self.waitingForPlayer = true
                DistributedNotificationCenter.default().postNotificationName(
                    MediaLaunch.query, object: nil, userInfo: nil, deliverImmediately: true)
            } else { self.arm() }
        }
        pending = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: check)
    }
    private var isQuiet: Bool {
        output != kAudioObjectUnknown && read(output, kAudioDevicePropertyDeviceIsRunningSomewhere) == 0
    }
    @objc func closed(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == MediaLaunch.appID { schedule() }
    }
    @objc func playerChanged(_ notification: Notification) {
        guard !ready else { return }
        let idle = notification.object as? String == "idle"
        if waitingForPlayer {
            waitingForPlayer = false
            if idle { arm() }
        } else if idle { schedule() }
    }

    private func arm() {
        guard !ready, isQuiet else { return }
        ready = true
        var deviceKey = address(kAudioHardwarePropertyDefaultOutputDevice)
        var runningKey = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        AudioObjectRemovePropertyListenerBlock(system, &deviceKey, .main, deviceChanged)
        AudioObjectRemovePropertyListenerBlock(output, &runningKey, .main, audioChanged)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        let commands = MPRemoteCommandCenter.shared()
        for command in [commands.playCommand, commands.togglePlayPauseCommand, commands.previousTrackCommand,
                        commands.nextTrackCommand, commands.pauseCommand] {
            command.isEnabled = true
            command.addTarget(handler: handleCommand)
        }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = [MPMediaItemPropertyTitle: "Abrir Compás", MPNowPlayingInfoPropertyPlaybackRate: 0.0]
        // Una sesión que nace en pausa no queda seleccionada en macOS. No se emite audio.
        center.playbackState = .playing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { center.playbackState = .paused }
    }

    lazy var handleCommand: (MPRemoteCommandEvent?) -> MPRemoteCommandHandlerStatus = { [weak self] _ in
        DispatchQueue.main.async { self?.openMenu() }
        return .success
    }

    func openMenu() {
        guard Date().timeIntervalSince(lastRequest) > 0.5 else { return }
        lastRequest = Date()
        if compasRunning {
            DistributedNotificationCenter.default().postNotificationName(
                MediaLaunch.showMenu, object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        // Contents/Library/LoginItems/CompasMediaLauncher.app
        let parent = (0..<4).reduce(bundleURL) { url, _ in url.deletingLastPathComponent() }
        guard Bundle(url: parent)?.bundleIdentifier == MediaLaunch.appID else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--show-media-menu"]
        MediaLaunch.workspace.openApplication(at: parent, configuration: config, completionHandler: nil)
    }
}

#if !TESTING
@main
#endif
enum LauncherEntry {
    @MainActor static func main() {
        let app = NSApplication.shared
        let launcher = Launcher()
        app.setActivationPolicy(.accessory)
        app.delegate = launcher
        withExtendedLifetime(launcher) { MediaLaunch.application.run() }
    }
}
