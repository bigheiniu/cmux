import Foundation
import Observation

/// A message just sent, shown greyed at the bottom until the transcript has it
/// (the poll can lag a couple of seconds behind the send).
enum PendingEcho {
    struct Item: Equatable, Sendable, Identifiable {
        let id: String
        let text: String
        let at: TimeInterval
        var queued = false

        init(text: String, at: TimeInterval, queued: Bool = false, id: String = UUID().uuidString) {
            self.id = id
            self.text = text
            self.at = at
            self.queued = queued
        }

        static func == (a: Item, b: Item) -> Bool { a.text == b.text && a.at == b.at && a.queued == b.queued }
    }

    /// A lost message must not linger: after this long the echo goes.
    static let maxAge: TimeInterval = 120
    /// Host and Mac clocks differ a little; a turn this much older still counts.
    static let clockSlack: TimeInterval = 10

    static func reconcile(_ items: [Item], turns: [Turn], now: TimeInterval) -> [Item] {
        items.filter { item in
            guard now - item.at <= maxAge else { return false }
            let wanted = normalized(item.text)
            return !turns.contains { turn in
                turn.role == .user && (turn.ts ?? now) >= item.at - clockSlack && normalized(turn.text) == wanted
            }
        }
    }

    static func normalized(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// The offline banner: shown once the last good update is this old.
enum ConnectionBanner {
    static let staleAfter: TimeInterval = 8

    static func isStale(lastUpdate: TimeInterval?, now: TimeInterval) -> Bool {
        guard let lastUpdate else { return false }
        return now - lastUpdate > staleAfter
    }
}

extension ComposerPolicy {
    /// While Claude works and the box is empty, Send becomes Stop (Escape).
    static func showsStop(state: String, draft: String) -> Bool {
        state == "working" && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Whether the pane showing the view is the focused one; set by the host so
/// an inactive pane can dim.
@MainActor @Observable
public final class RemoteConversationFocus {
    public var isActive: Bool
    public init(isActive: Bool = true) { self.isActive = isActive }
}
