#if os(Linux)
import Foundation
import MonkeysPawCore

/// GNOME owns the keys. Only Flatpak needs to remember the last confirmed
/// login choice, because it cannot inspect the host's autostart directory.
final class GnomeStartup {
    private enum Marker: String {
        case login = "start-at-login"
        case shortcuts = "gnome-portal-shortcuts-v1"
    }

    private let files: FileStore
    private let nativeLogin: FileStore?
    private let log: LogSink
    private let transport: LinuxPortalTransport
    private let parent: PortalParentProvider

    init?(session: DesktopSession, paths: LinuxPaths, log: LogSink,
          transport: LinuxPortalTransport, parent: @escaping PortalParentProvider) {
        switch session {
        case .gnomeWayland, .gnomeX11:
            do { nativeLogin = try RootedFileStore(root: paths.autostartDirectory) }
            catch { nativeLogin = UnavailableFileStore() }
        case .flatpak(.gnomeWayland), .flatpak(.gnomeX11): nativeLogin = nil
        default: return nil
        }
        do { files = try RootedFileStore(root: paths.dataDirectory) }
        catch { files = UnavailableFileStore() }
        self.log = log
        self.transport = transport
        self.parent = parent
    }

    var restoresShortcuts: Bool { marked(.shortcuts) }
    var startsAtLogin: Bool {
        guard let nativeLogin else { return marked(.login) }
        return (try? nativeLogin.read(at: Self.entryName)) == Self.entry
    }

    // A D-Bus launch can lack a systemd app unit. Older portals then create
    // an anonymous ".desktop" entry even when they report success.
    private static let entryName = AppIdentity.linuxAppID + ".desktop"
    private static let entry = Data("""
        [Desktop Entry]
        Type=Application
        Name=\(AppIdentity.displayName)
        TryExec=\(AppIdentity.binaryName)
        Exec=\(AppIdentity.binaryName) --gapplication-service
        OnlyShowIn=GNOME;

        """.utf8)

    private func changeNativeLogin(_ store: FileStore, enabled: Bool) -> LoginChangeResult {
        do {
            if try store.stamp(at: Self.entryName) == nil {
                if enabled { try store.create(Self.entry, at: Self.entryName) }
            } else {
                // Leave existing manual entries and external edits intact.
                guard try store.read(at: Self.entryName) == Self.entry else { return .conflict }
                if !enabled { try store.delete(at: Self.entryName) }
            }
            return .confirmed
        } catch { return .failed }
    }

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
        if let nativeLogin {
            done(changeNativeLogin(nativeLogin, enabled: enabled))
            return
        }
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
