#if os(Linux)
import Foundation
import MonkeysPawCore

/// GNOME owns the keys and the login entry. These private markers remember
/// which requests it accepted, independently for native and Flatpak installs.
final class GnomeStartup {
    private enum Marker: String {
        case login = "start-at-login"
        case shortcuts = "gnome-portal-shortcuts-v1"
    }

    private let files: FileStore
    private let log: LogSink
    private let transport: LinuxPortalTransport
    private let parent: PortalParentProvider

    init?(session: DesktopSession, paths: LinuxPaths, log: LogSink,
          transport: LinuxPortalTransport, parent: @escaping PortalParentProvider) {
        switch session {
        case .gnomeWayland, .gnomeX11, .flatpak(.gnomeWayland), .flatpak(.gnomeX11): break
        default: return nil
        }
        do { files = try RootedFileStore(root: paths.dataDirectory) }
        catch { files = UnavailableFileStore() }
        self.log = log
        self.transport = transport
        self.parent = parent
    }

    var restoresShortcuts: Bool { marked(.shortcuts) }
    var startsAtLogin: Bool { marked(.login) }

    func rememberShortcuts(_ enabled: Bool) {
        if !save(.shortcuts, enabled: enabled) {
            log.write(.warning, "Could not save the GNOME shortcut preference")
        }
    }

    private func marked(_ marker: Marker) -> Bool {
        do { return try files.stamp(at: marker.rawValue) != nil }
        catch {
            log.write(.warning, "Could not read the GNOME startup preference")
            return false
        }
    }

    private func save(_ marker: Marker, enabled: Bool) -> Bool {
        do {
            let present = try files.stamp(at: marker.rawValue) != nil
            guard present != enabled else { return true }
            if enabled { try files.writePrivate(Data(), at: marker.rawValue) }
            else { try files.delete(at: marker.rawValue) }
            return true
        } catch { return false }
    }

    func changeLogin(_ enabled: Bool, done: @escaping (LoginChangeResult) -> Void) {
        parent { [weak self] lease in
            guard let self else { lease.close(); return }
            self.transport.request(interface: .background, method: "RequestBackground",
                arguments: [.string(lease.identifier)], options: [
                    "reason": .string(LinuxSettingsStrings.loginReason),
                    "autostart": .boolean(enabled),
                    "commandline": .strings([AppIdentity.binaryName, "--gapplication-service"]),
                    "dbus-activatable": .boolean(false),
                ], deadline: ContinuousClock.now.advanced(by: Limits.portalConsentTimeout)) { [weak self] result in
                    lease.close()
                    guard let self else { return }
                    guard case .success(let response) = result, response.background == true,
                          response.autostart == enabled else { done(.failed); return }
                    done(self.save(.login, enabled: enabled) ? .confirmed : .unsaved)
                }
        }
    }
}
#endif
