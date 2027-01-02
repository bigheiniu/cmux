import Foundation

/// User-facing text, from this package's String Catalog.
enum L {
    static var terminal: String { String(localized: "remoteConversation.terminal", defaultValue: "Show Terminal", bundle: .module) }
    static var terminalHelp: String { String(localized: "remoteConversation.terminal.help", defaultValue: "Switch this pane back to the terminal", bundle: .module) }
    static var myMessages: String { String(localized: "remoteConversation.mine.menu", defaultValue: "My messages", bundle: .module) }
    static var noMessages: String { String(localized: "remoteConversation.mine.empty", defaultValue: "No messages yet", bundle: .module) }
    static var previousMine: String { String(localized: "remoteConversation.mine.previous", defaultValue: "Previous message (Option-Up)", bundle: .module) }
    static var nextMine: String { String(localized: "remoteConversation.mine.next", defaultValue: "Next message (Option-Down)", bundle: .module) }
    static var latest: String { String(localized: "remoteConversation.latest", defaultValue: "Jump to latest", bundle: .module) }
    static var loadEarlier: String { String(localized: "remoteConversation.loadEarlier", defaultValue: "Load earlier messages", bundle: .module) }
    static var waitingTitle: String { String(localized: "remoteConversation.pending.title", defaultValue: "Claude is waiting for you", bundle: .module) }
    static var openTerminal: String { String(localized: "remoteConversation.pending.openTerminal", defaultValue: "Open Terminal", bundle: .module) }
    static var nextTitle: String { String(localized: "remoteConversation.next.title", defaultValue: "Next", bundle: .module) }
    static var sendSelected: String { String(localized: "remoteConversation.next.send", defaultValue: "Send selected", bundle: .module) }
    static var sending: String { String(localized: "remoteConversation.send.sending", defaultValue: "Sending…", bundle: .module) }
    static var sent: String { String(localized: "remoteConversation.send.sent", defaultValue: "Sent", bundle: .module) }
    static var maybeSent: String { String(localized: "remoteConversation.send.maybe", defaultValue: "May not have been submitted. Check the terminal.", bundle: .module) }
    static func notSent(_ reason: String) -> String { String(localized: "remoteConversation.send.failed", defaultValue: "Not sent: \(reason)", bundle: .module) }
    static var retry: String { String(localized: "remoteConversation.send.retry", defaultValue: "Retry", bundle: .module) }
    static var loading: String { String(localized: "remoteConversation.status.loading", defaultValue: "Loading conversation…", bundle: .module) }
    static var warming: String { String(localized: "remoteConversation.status.warming", defaultValue: "bmux-mobile is starting…", bundle: .module) }
    static func unreachable(_ detail: String) -> String { String(localized: "remoteConversation.status.unreachable", defaultValue: "Can’t reach bmux-mobile: \(detail)", bundle: .module) }
    static var signInExpired: String { String(localized: "remoteConversation.status.signInExpired", defaultValue: "The answer did not come from bmux-mobile. Its sign-in may have expired.", bundle: .module) }
    static func notFound(_ name: String) -> String { String(localized: "remoteConversation.status.notFound", defaultValue: "No session named \(name)", bundle: .module) }
    static var empty: String { String(localized: "remoteConversation.status.empty", defaultValue: "No conversation to show for this session.", bundle: .module) }
    static var stateWorking: String { String(localized: "remoteConversation.state.working", defaultValue: "Working", bundle: .module) }
    static var stateWaiting: String { String(localized: "remoteConversation.state.waiting", defaultValue: "Waiting", bundle: .module) }
    static var stateDone: String { String(localized: "remoteConversation.state.done", defaultValue: "Done", bundle: .module) }
    static var messagePlaceholder: String { String(localized: "remoteConversation.composer.placeholder", defaultValue: "Message Claude (Return to send, Option-Return for a new line)", bundle: .module) }
    static var send: String { String(localized: "remoteConversation.composer.send", defaultValue: "Send", bundle: .module) }
    static var slashInTerminal: String { String(localized: "remoteConversation.composer.slash", defaultValue: "Slash commands run in the terminal.", bundle: .module) }
    static var pendingInTerminal: String { String(localized: "remoteConversation.composer.pending", defaultValue: "Claude is asking something: answer it in the terminal.", bundle: .module) }
    static var tooLong: String { String(localized: "remoteConversation.composer.tooLong", defaultValue: "Too long: messages are limited to 16 KB.", bundle: .module) }
    static var textSmaller: String { String(localized: "remoteConversation.text.smaller", defaultValue: "Smaller text", bundle: .module) }
    static var textLarger: String { String(localized: "remoteConversation.text.larger", defaultValue: "Larger text", bundle: .module) }
    static var stop: String { String(localized: "remoteConversation.composer.stop", defaultValue: "Stop Claude (Escape)", bundle: .module) }
    static var queued: String { String(localized: "remoteConversation.echo.queued", defaultValue: "Queued: Claude reads it after the current step", bundle: .module) }
    static func newMessages(_ n: Int) -> String { String(localized: "remoteConversation.newMessages", defaultValue: "\(n) new", bundle: .module) }
    static func offline(_ time: String) -> String { String(localized: "remoteConversation.offline", defaultValue: "Offline. Last update at \(time); retrying…", bundle: .module) }
    static var stateIdle: String { String(localized: "remoteConversation.state.idle", defaultValue: "Idle", bundle: .module) }
}
