#if os(Linux)
import CGtk
import Foundation
import MonkeysPawCore
import XCTest
@testable import MonkeysPawLinux

final class LinuxPortalCompositionTests: XCTestCase {
    private var portal: FakePortal!
    private var application: UnsafeMutablePointer<GtkApplication>!
    private var environment: LinuxEnvironment!
    private var tools: FakeLinuxTools!

    override func setUpWithError() throws {
        let address = try FakePortal.requirePrivateBus()
        application = try GTKTestSupport.application()
        portal = try FakePortal(address: address)
        portal.behavior = .sessions
        try portal.ownName()
        try portal.ownNotifications()
        tools = try PortalSessionTestSupport.tools()
        tools.environment["XDG_CURRENT_DESKTOP"] = "GNOME"
        tools.environment["XDG_SESSION_TYPE"] = "wayland"
        let root = LinuxPaths(environment: tools.environment).documentsDirectory.appendingPathComponent("MonkeysPaw")
        try RootedFileStore(root: root).write(Data(DeliveryStrings.testPrompt.utf8), at: "test.md")
        environment = LinuxEnvironment(application: application, environment: tools.environment)
    }

    override func tearDown() {
        environment?.shutdown()
        environment = nil
        if let application { GTKTestSupport.destroy(application) }
        application = nil
        portal?.shutdown()
        portal = nil
        tools = nil
    }

    private func row(_ kind: SetupRow.Kind) -> SetupRow? {
        environment.setupModel.rows.first { $0.kind == kind }
    }

    private func start() {
        environment.start()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration != nil && self.portal.propertyCalls.count >= 3 })
    }

    private func restart() {
        let probes = portal.propertyCalls.count
        environment.shutdown()
        environment = LinuxEnvironment(application: application, environment: tools.environment)
        start()
        XCTAssertTrue(GTKTestSupport.spin { self.portal.propertyCalls.count >= probes + 3 })
    }

    func testGnomeRestoresPortalActionsAfterRestartEvenWhenListIsEmpty() throws {
        // GNOME may only return the user's saved triggers in the Bind reply.
        portal.boundShortcuts = "[('toggle', {'trigger_description': <'Super+P'>}), ('repeat', {'trigger_description': <'Alt+R'>})]"
        start()
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        let first = try XCTUnwrap(portal.sessionOwners.keys.first)
        restart()
        let model = environment.shortcutsSettingsModel
        XCTAssertTrue(GTKTestSupport.spin { model.repeatLast.binding == .reported("Alt+R") })
        XCTAssertEqual(model.togglePicker.binding, .reported("Super+P"))
        XCTAssertEqual(model.togglePicker.verification, .notStarted)
        let calls = portal.calls.filter { $0.method == "BindShortcuts" }
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(portal.hostRegistrations.map(\.appID), [AppIdentity.linuxAppID, AppIdentity.linuxAppID])
        XCTAssertEqual(portal.hostRegistrations.map(\.sender), calls.map(\.sender))
        let bind = try XCTUnwrap(calls.last)
        let session = portal.text(bind, index: 0)
        XCTAssertNotEqual(session, first)
        XCTAssertEqual(portal.shortcuts(bind).map(\.id), ["toggle", "repeat"])
        XCTAssertTrue(portal.shortcuts(bind).allSatisfy { $0.properties["preferred_trigger"] == nil })
        XCTAssertFalse(tools.arguments.contains { $0.first == "set" })
        model.beginVerification(.togglePicker)
        XCTAssertTrue(GTKTestSupport.spin { model.togglePicker.verification == .waiting })
        portal.emit(member: "Activated", body: "(objectpath '\(session)', 'toggle', uint64 1, @a{sv} {})")
        XCTAssertTrue(GTKTestSupport.spin { model.togglePicker.verification == .verified })
    }

    func testGnomeFlatpakRestoresOnlyAfterGrantAndStopsAfterDenial() {
        tools.environment["FLATPAK_ID"] = AppIdentity.linuxAppID
        restart()
        XCTAssertTrue(portal.calls.isEmpty)
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        restart()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        XCTAssertTrue(GTKTestSupport.spin { self.environment.shortcutsSettingsModel.repeatLast.registrationStatus == .unbound })
        portal.responses["BindShortcuts"] = "(uint32 2, @a{sv} {})"
        restart()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .failed })
        restart()
        XCTAssertEqual(portal.calls.filter { $0.method == "BindShortcuts" }.count, 3)
        XCTAssertTrue(portal.hostRegistrations.isEmpty)
        XCTAssertTrue(tools.arguments.isEmpty)
    }

    func testGnomeRestartLeavesNewCustomBindingAlone() {
        start()
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        tools.environment["FAKE_BINDINGS"] = "['/custom0/']"
        tools.environment["FAKE_NAME"] = "\"Monkey's Paw: toggle\""
        restart()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.detail == LinuxStrings.shortcutMigrationBlocked })
        XCTAssertFalse(tools.arguments.contains { $0.first == "set" })
        XCTAssertEqual(portal.calls.filter { $0.method == "CreateSession" }.count, 1)
    }

    func testGnomeLoginRestoresWhenPortalStartsLate() throws {
        start()
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        environment.shutdown()
        portal.dropName()
        environment = LinuxEnvironment(application: application, environment: tools.environment)
        environment.start()
        // Simulate the session bus accepting connections before GNOME has
        // finished starting the desktop portal.
        XCTAssertTrue(GTKTestSupport.spin { self.row(.portal)?.status == .needsAction(fix: LinuxStrings.portalUnavailable) })
        try portal.ownName()
        XCTAssertTrue(GTKTestSupport.spin(until: { self.row(.hotkey)?.registration?.status == .registered },
                                         timeout: .seconds(5)))
        XCTAssertEqual(portal.calls.filter { $0.method == "BindShortcuts" }.count, 2)
        XCTAssertEqual(portal.hostRegistrations.last?.sender, portal.calls.last?.sender)
    }

    func testServiceStartupOnlyProbesAndSetupOwnsConsentAndVerification() throws {
        start()
        XCTAssertTrue(portal.calls.isEmpty)
        XCTAssertTrue(tools.arguments.isEmpty)
        XCTAssertEqual(row(.hotkey)?.registration?.mechanism, .globalShortcutsPortal)
        XCTAssertNotEqual(row(.portal)?.status, .ok)
        environment.setupModel.fix(.portal)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.portal)?.status == .ok })
        XCTAssertEqual(portal.calls.map(\.method), ["CreateSession", "SelectDevices", "Start"])
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        XCTAssertFalse(tools.arguments.contains { $0.first == "set" })
        environment.setupModel.beginHotkeyVerification()
        environment.activateToggle()
        XCTAssertTrue(GTKTestSupport.spin { gtk_widget_get_visible(self.environment.panel.clipboardOwner) != 0 })
        XCTAssertNotEqual(row(.hotkey)?.status, .ok)
        let shortcutSession = try XCTUnwrap(portal.sessionOwners.first { $0.key.hasSuffix(PortalHotkeyBackend.sessionToken) }?.key)
        portal.emit(member: "Activated", body: "(objectpath '\(shortcutSession)', 'toggle', uint64 1, {'activation_token': <'native-fixture'>})")
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.status == .ok })
        XCTAssertEqual(row(.hotkey)?.registration?.configuration, .systemSettings)
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.portal.ordinaryCalls.contains { $0.method == "ConfigureShortcuts" } })
        portal.emit(member: "Closed", body: "(@a{sv} {},)", path: shortcutSession)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .failed })
        XCTAssertNotEqual(row(.hotkey)?.status, .ok)
    }

    func testRepeatSetupBindsBothActionsAndOnlyPortalActivationVerifiesRepeat() throws {
        portal.boundShortcuts = "[('toggle', {'trigger_description': <'Alt+P'>}), ('repeat', {'trigger_description': <'Alt+R'>})]"
        start()
        environment.setupModel.fix(.hotkey, action: .repeatLast)
        let model = environment.shortcutsSettingsModel
        XCTAssertTrue(GTKTestSupport.spin { model.repeatLast.registrationStatus == .registered })
        let bind = try XCTUnwrap(portal.calls.first { $0.method == "BindShortcuts" })
        XCTAssertEqual(portal.shortcuts(bind).map(\.id), ["toggle", "repeat"])
        XCTAssertNil(portal.shortcuts(bind).first { $0.id == "repeat" }?.properties["preferred_trigger"])
        model.beginVerification(.repeatLast)
        XCTAssertTrue(GTKTestSupport.spin { model.repeatLast.verification == .waiting })
        environment.activateRepeat()
        XCTAssertTrue(GTKTestSupport.spin { environment.repeatModel?.result == .nothingToRepeat })
        XCTAssertEqual(model.repeatLast.verification, .waiting)
        XCTAssertEqual(model.togglePicker.verification, .notStarted)
        let session = try XCTUnwrap(portal.sessionOwners.keys.first { $0.hasSuffix(PortalHotkeyBackend.sessionToken) })
        portal.emit(member: "Activated", body: "(objectpath '\(session)', 'repeat', uint64 1, {'activation_token': <'repeat-fixture'>})")
        XCTAssertTrue(GTKTestSupport.spin { model.repeatLast.verification == .verified })
        XCTAssertEqual(model.togglePicker.verification, .notStarted)
        model.performPlatformChange(for: .repeatLast)
        XCTAssertTrue(GTKTestSupport.spin { portal.ordinaryCalls.contains { $0.method == "ConfigureShortcuts" } })
        XCTAssertEqual(portal.calls.filter { $0.method == "BindShortcuts" }.count, 1)
        XCTAssertEqual(model.repeatLast.binding, .reported("Alt+R"))
    }

    func testSelfTestDoesNotStartConsentAndReportsPerBackendFailure() {
        var report: SelfTestReport?
        environment.runSelfTest { report = $0 }
        XCTAssertTrue(GTKTestSupport.spin(until: { report != nil }, timeout: .seconds(4)))
        XCTAssertEqual(report?.session, .gnomeWayland)
        XCTAssertEqual(report?.results.map(\.backend), [.remoteDesktopPortal, .ydotool])
        XCTAssertEqual(report?.results.first?.status, .failed(.backendUnavailable))
        XCTAssertTrue(portal.calls.isEmpty)
        XCTAssertTrue(tools.arguments.isEmpty)
    }

    func testPickerIntentUsesRealPortalInjectorAndFailureCacheFallsThrough() {
        start()
        environment.pickerModel.open()
        environment.pickerModel.use(mode: .paste(.terminal))
        XCTAssertTrue(GTKTestSupport.spin { self.portal.ordinaryCalls.filter { $0.method == "NotifyKeyboardKeysym" }.count == 6 })
        XCTAssertTrue(GTKTestSupport.spin { self.environment.pickerModel.state == .done(.pasted(.remoteDesktopPortal)) })
        XCTAssertEqual(portal.ordinaryCalls.map { portal.keys($0).0 }, [0xffe3, 0xffe1, 0x76, 0x76, 0xffe1, 0xffe3])
        XCTAssertTrue(tools.arguments.isEmpty)
        environment.pickerModel.open()
        portal.methodError = "org.freedesktop.portal.Error.Failed"
        environment.pickerModel.use(mode: .paste(.standard))
        XCTAssertTrue(GTKTestSupport.spin { if case .done = self.environment.pickerModel.state { return true }; return false })
        let calls = portal.ordinaryCalls.count
        environment.pickerModel.open()
        environment.pickerModel.use(mode: .paste(.standard))
        XCTAssertTrue(GTKTestSupport.spin { if case .done = self.environment.pickerModel.state { return true }; return false })
        XCTAssertEqual(portal.ordinaryCalls.count, calls)
        guard case .done(.copiedOnly(.backendsFailed(let failures))) = environment.pickerModel.state else {
            return XCTFail("Expected copy fallback")
        }
        XCTAssertEqual(failures.map(\.backend), [.remoteDesktopPortal, .ydotool])
        // Delivery completes before GNotification's asynchronous acknowledgement.
        // Do not disconnect the fake daemon while its native call is pending.
        XCTAssertTrue(GTKTestSupport.spin { self.portal.notificationCount == 2 })
    }

    func testUnsupportedGnomeServiceDoesNotInstallUntilSetupIntent() {
        portal.versions[PortalInterface.globalShortcuts.rawValue] = 0
        start()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.mechanism == .gnomeCustomKeybinding })
        XCTAssertFalse(tools.arguments.contains { $0.first == "set" })
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        XCTAssertTrue(tools.arguments.contains { $0.first == "set" })
        XCTAssertTrue(portal.calls.isEmpty)
    }

    func testGnomeFallbackReadsUserEditedKeyOnRestartWithoutReinstalling() throws {
        portal.versions[PortalInterface.globalShortcuts.rawValue] = 0
        start()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.mechanism == .gnomeCustomKeybinding })
        environment.setupModel.fix(.hotkey)
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .registered })
        let writes = tools.arguments.filter { $0.first == "set" }
        let settings = try XCTUnwrap(tools.environment["FAKE_SETTINGS"])
        let binding = settings + GnomeKeybindingInstaller.basePath + "custom0/binding"
        try "'<Super>j'".write(toFile: binding, atomically: true, encoding: .utf8)
        restart()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.detail == "<Super>j" })
        XCTAssertEqual(row(.hotkey)?.registration?.status, .registered)
        try "''".write(toFile: binding, atomically: true, encoding: .utf8)
        restart()
        XCTAssertTrue(GTKTestSupport.spin { self.row(.hotkey)?.registration?.status == .unbound })
        XCTAssertEqual(tools.arguments.filter { $0.first == "set" }, writes)
        XCTAssertTrue(portal.calls.isEmpty)
    }

    func testFlatpakUsesPortalOnlyAndPreservesHostIdentity() {
        environment.shutdown()
        tools.environment["FLATPAK_ID"] = AppIdentity.linuxAppID
        environment = LinuxEnvironment(application: application, environment: tools.environment)
        start()
        environment.pickerModel.open()
        environment.pickerModel.use(mode: .paste(.standard))
        XCTAssertTrue(GTKTestSupport.spin { self.environment.pickerModel.state == .done(.pasted(.remoteDesktopPortal)) })
        XCTAssertEqual(environment.setupModel.session, .flatpak(host: .gnomeWayland))
        XCTAssertEqual(row(.ydotool)?.status, .notApplicable)
        XCTAssertTrue(tools.arguments.isEmpty)
    }

    func testNativeX11IdentifierIsHexadecimalAndNoWindowUsesEmptyParent() throws {
        let native = PortalWindow(application: application)
        var identifier: String?
        native.parent { identifier = $0.identifier; $0.close() }
        XCTAssertEqual(identifier, "")
        let window = try XCTUnwrap(gtk_application_window_new(application))
        gtk_window_present(mp_window(window))
        XCTAssertTrue(GTKTestSupport.spin { gtk_widget_get_mapped(window) != 0 })
        let raw = try XCTUnwrap(mp_portal_x11_parent(mp_window(window)))
        defer { g_free(raw) }
        let text = String(cString: raw)
        XCTAssertTrue(text.hasPrefix("x11:"))
        XCTAssertNotNil(UInt64(text.dropFirst(4), radix: 16))
    }
}
#endif
