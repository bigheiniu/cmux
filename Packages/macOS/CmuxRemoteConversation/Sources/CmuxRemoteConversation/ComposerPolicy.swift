import Foundation

/// What the message box may send. Slash commands and answers to a pending
/// prompt (permission, question, plan) belong in the terminal, where Claude
/// shows its own picker.
enum ComposerPolicy {
    enum TerminalReason: Equatable { case slashCommand, pendingPrompt }
    enum Check: Equatable {
        case send(String)
        case empty
        case tooLong
        case needsTerminal(TerminalReason)
    }

    /// The server refuses text over 16 KB.
    static let maxBytes = 16 * 1024

    static func check(_ draft: String, pending: Bool) -> Check {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        if text.hasPrefix("/") { return .needsTerminal(.slashCommand) }
        if pending { return .needsTerminal(.pendingPrompt) }
        guard text.utf8.count <= maxBytes else { return .tooLong }
        return .send(text)
    }

    struct Submitted: Equatable {
        let text: String
        let at: TimeInterval
    }

    /// A second Return right after a send (the box did not clear yet) must not send it again.
    static let repeatWindow: TimeInterval = 5

    static func isRepeat(_ text: String, last: Submitted?, now: TimeInterval) -> Bool {
        guard let last else { return false }
        return last.text == text && now - last.at < repeatWindow
    }

    /// Keep the draft only when nothing reached Claude; after a maybe the text
    /// may already sit in its input, and a refill invites sending it twice.
    static func keepsDraft(after outcome: SendOutcome) -> Bool {
        switch outcome {
        case .failed, .signInExpired: return true
        case .sent, .maybe: return false
        }
    }
}
