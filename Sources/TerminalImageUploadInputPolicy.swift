import Foundation

/// Whether a pasted image's upload keeps the terminal accepting keys.
///
/// By default a paste holds every key typed until its text arrives, so input
/// stays in order. An upload to a remote host can take seconds; with this on,
/// the paste finishes empty at once and the remote path is typed at the cursor
/// when the upload ends, as a file drop already does.
enum TerminalImageUploadInputPolicy {
    static let defaultsKey = "terminal.imageUploadKeepsTyping"

    static func keepsTyping(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: defaultsKey) as? Bool ?? true
    }

    static func releasesInput(for plan: TerminalImageTransferPlan, keepsTyping: Bool) -> Bool {
        guard keepsTyping, case .uploadFiles = plan else { return false }
        return true
    }
}
