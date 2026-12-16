#if os(Linux)

/// Copy for the Settings window structure itself; per-page copy stays in the
/// page's own strings file.
enum LinuxSettingsStrings {
    static let pageSwitcher = "Settings pages"
    static let library = "Library"
    static let startAtLogin = "Start at login"
    static let loginReason = "Run Monkey's Paw in the background so your shortcuts work after you sign in."
    static let loginConflict = "A different startup entry already exists. Check your GNOME startup applications."
    static let loginFailed = "Couldn’t change startup. Check your permissions and try again."
    static let loginUnsaved = "GNOME accepted this change, but Monkey's Paw couldn’t save it. Check your data folder permissions."
    static let rememberedValues = "Remembered values"
    static let fieldValues = "Field values"
    static let pasting = "Pasting"
    static let status = "Status"
    static let connection = "Connection"
    static let profileDetails = "Profile details"
}
#endif
