#if os(Linux)
enum LoginChangeResult { case confirmed, unsaved, conflict, failed }

/// The Background portal reports the login setting only when changing it.
/// Keep the last confirmed value if the request fails or the user cancels.
final class LinuxLoginSettingsModel {
    private let change: (Bool, @escaping (LoginChangeResult) -> Void) -> Void
    private(set) var enabled: Bool
    private(set) var pending: Bool?
    private(set) var error: String?
    var onChange: (() -> Void)?

    init(enabled: Bool, change: @escaping (Bool, @escaping (LoginChangeResult) -> Void) -> Void) {
        self.enabled = enabled
        self.change = change
    }

    func setEnabled(_ requested: Bool) {
        guard pending == nil, requested != enabled else { return }
        pending = requested
        error = nil
        onChange?()
        change(requested) { [weak self] result in
            guard let self else { return }
            self.pending = nil
            switch result {
            case .confirmed: self.enabled = requested
            case .unsaved:
                self.enabled = requested
                self.error = LinuxSettingsStrings.loginUnsaved
            case .conflict: self.error = LinuxSettingsStrings.loginConflict
            case .failed: self.error = LinuxSettingsStrings.loginFailed
            }
            self.onChange?()
        }
    }
}
#endif
