import CmuxCommandPalette
import Foundation

/// Command palette rows an external tool supplies at runtime.
///
/// `palette.set_items {key, label?, items: [{id?, title, subtitle?, keywords?, value}]}`
/// replaces one group; `palette.clear_items {key?}` drops one or all. The rows
/// join the switcher's search results (never the empty list), labelled with
/// the group's `label`. A group may set `prefix` ("t" makes `t:` search only
/// it) and `default` (the switcher then opens on default groups alone, with
/// `w:` for workspaces); see ``CommandPaletteSwitcherRoute``. Choosing a row publishes `sidebar.feed.action
/// {key, value}` on the event bus, the same event a custom sidebar tap sends,
/// so the tool that pushed the rows acts on it. Groups live only in memory and
/// vanish on relaunch; the pushing tool re-sends them.
final class CommandPaletteExternalItemStore: @unchecked Sendable {
    struct Item: Equatable, Sendable {
        let id: String
        let title: String
        let subtitle: String
        let keywords: [String]
        let value: String
    }

    struct Group: Equatable, Sendable {
        let key: String
        let label: String
        let items: [Item]
        var prefix: String = ""
        var isDefault: Bool = false
    }

    /// What the switcher needs to route a query, without the rows.
    struct Routing: Equatable, Sendable {
        let key: String
        let prefix: String
        let isDefault: Bool
    }

    /// Prefix the switcher keeps for workspaces while a default group owns it.
    static let workspacesPrefix = "w"

    static let shared = CommandPaletteExternalItemStore()
    static let didChangeNotification = Notification.Name("CommandPaletteExternalItemStore.didChange")

    /// Bounds keep a misbehaving pusher from bloating every palette search.
    static let maxGroups = 16
    static let maxItemsPerGroup = 2000
    static let maxTextLength = 300
    static let maxKeywordsPerItem = 16

    private let lock = NSLock()
    private var groups: [String: Group] = [:]
    private var revision = 0

    /// Replaces `group.key`. Returns `false` when the key is new and the store
    /// already holds ``maxGroups`` groups.
    @discardableResult
    func set(_ group: Group) -> Bool {
        lock.lock()
        if groups[group.key] == nil, groups.count >= Self.maxGroups {
            lock.unlock()
            return false
        }
        let changed = groups[group.key] != group
        groups[group.key] = group
        if changed { revision &+= 1 }
        lock.unlock()
        if changed { Self.postChange() }
        return true
    }

    /// Removes one group, or every group when `key` is nil. Returns how many were removed.
    @discardableResult
    func remove(_ key: String?) -> Int {
        lock.lock()
        let removed: Int
        if let key {
            removed = groups.removeValue(forKey: key) == nil ? 0 : 1
        } else {
            removed = groups.count
            groups.removeAll()
        }
        if removed > 0 { revision &+= 1 }
        lock.unlock()
        if removed > 0 { Self.postChange() }
        return removed
    }

    /// The groups in key order, with a revision that changes whenever they do.
    func snapshot() -> (revision: Int, groups: [Group]) {
        lock.lock()
        defer { lock.unlock() }
        return (revision, groups.values.sorted { $0.key < $1.key })
    }

    /// Every group's prefix and default flag, in key order.
    func routing() -> [Routing] {
        lock.lock()
        defer { lock.unlock() }
        return groups.values
            .sorted { $0.key < $1.key }
            .map { Routing(key: $0.key, prefix: $0.prefix, isDefault: $0.isDefault) }
    }

    /// The groups named by `keys`, in key order.
    func groups(keys: [String]) -> [Group] {
        lock.lock()
        defer { lock.unlock() }
        return keys.sorted().compactMap { groups[$0] }
    }

    /// A group prefix, lowercased, or nil when it is not 1-8 letters or digits
    /// or is the reserved workspaces prefix.
    static func normalizedPrefix(_ raw: String) -> String? {
        let prefix = raw.lowercased()
        guard (1...8).contains(prefix.count),
              prefix.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII }),
              prefix != workspacesPrefix else { return nil }
        return prefix
    }

    private static func postChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: CommandPaletteExternalItemStore.shared)
        }
    }

    /// Display text: control characters dropped, whitespace collapsed, capped.
    static func cleanText(_ raw: String) -> String {
        let scalars = raw.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) }
        let collapsed = String(scalars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return String(collapsed.prefix(maxTextLength))
    }

    /// The group a `palette.set_items` request describes, or nil when `items`
    /// is not an array of objects with a non-empty `title` and string `value`.
    static func group(
        key: String,
        label: String?,
        items rawItems: Any?,
        prefix: String = "",
        isDefault: Bool = false
    ) -> Group? {
        guard let rawItems = rawItems as? [Any], rawItems.count <= maxItemsPerGroup else { return nil }
        var items: [Item] = []
        items.reserveCapacity(rawItems.count)
        var seenIDs = Set<String>()
        for (index, raw) in rawItems.enumerated() {
            guard let object = raw as? [String: Any],
                  let rawTitle = object["title"] as? String,
                  let value = object["value"] as? String,
                  value.utf8.count <= 4096 else { return nil }
            let title = cleanText(rawTitle)
            guard !title.isEmpty else { return nil }
            let rawID = (object["id"] as? String).map(cleanText) ?? ""
            var id = rawID.isEmpty ? String(index) : rawID
            if seenIDs.contains(id) { id += "#\(index)" }
            seenIDs.insert(id)
            let keywords = ((object["keywords"] as? [Any]) ?? [])
                .compactMap { $0 as? String }
                .map(cleanText)
                .filter { !$0.isEmpty }
                .prefix(maxKeywordsPerItem)
            items.append(Item(
                id: id,
                title: title,
                subtitle: cleanText(object["subtitle"] as? String ?? ""),
                keywords: Array(keywords),
                value: value
            ))
        }
        let cleanedLabel = cleanText(label ?? "")
        return Group(
            key: key,
            label: cleanedLabel.isEmpty ? key : cleanedLabel,
            items: items,
            prefix: prefix,
            isDefault: isDefault
        )
    }
}

/// Which rows a switcher query shows, and the text left to match.
///
/// `<prefix>:` shows only the groups with that prefix. Otherwise, when some
/// group is a default, the switcher shows only default groups (even before
/// typing) and `w:` brings workspaces back. With no default group, rows join
/// workspace results once something is typed.
struct CommandPaletteSwitcherRoute: Equatable, Sendable {
    var externalKeys: [String]
    var includesWorkspaces: Bool
    var matchingQuery: String

    static func route(query: String, groups: [CommandPaletteExternalItemStore.Routing]) -> CommandPaletteSwitcherRoute {
        let full = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDefault = groups.contains { $0.isDefault }
        if let colon = full.firstIndex(of: ":") {
            let head = full[..<colon].lowercased()
            let rest = full[full.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let matched = groups.filter { !$0.prefix.isEmpty && $0.prefix == head }.map(\.key)
            if !matched.isEmpty {
                return CommandPaletteSwitcherRoute(externalKeys: matched, includesWorkspaces: false, matchingQuery: rest)
            }
            if hasDefault, head == CommandPaletteExternalItemStore.workspacesPrefix {
                return CommandPaletteSwitcherRoute(externalKeys: [], includesWorkspaces: true, matchingQuery: rest)
            }
        }
        if hasDefault {
            return CommandPaletteSwitcherRoute(
                externalKeys: groups.filter(\.isDefault).map(\.key),
                includesWorkspaces: false,
                matchingQuery: full
            )
        }
        return CommandPaletteSwitcherRoute(
            externalKeys: full.isEmpty ? [] : groups.map(\.key),
            includesWorkspaces: true,
            matchingQuery: full
        )
    }

    /// The route for `query` against the live store.
    static func current(query: String) -> CommandPaletteSwitcherRoute {
        route(query: query, groups: CommandPaletteExternalItemStore.shared.routing())
    }
}

/// Maps external groups to switcher rows. Kept free of ContentView state so
/// tests can reach it.
enum CommandPaletteExternalItemCommands {
    static func commands(
        groups: [CommandPaletteExternalItemStore.Group],
        startRank: Int,
        run: @escaping (_ key: String, _ value: String) -> Void
    ) -> [CommandPaletteCommand] {
        var rank = startRank
        var out: [CommandPaletteCommand] = []
        for group in groups {
            for item in group.items {
                let key = group.key
                let value = item.value
                out.append(CommandPaletteCommand(
                    id: "switcher.external.\(group.key).\(item.id)",
                    rank: rank,
                    title: item.title,
                    subtitle: item.subtitle.isEmpty ? group.label : group.label + " • " + item.subtitle,
                    shortcutHint: nil,
                    kindLabel: group.label,
                    keywords: [group.label] + item.keywords,
                    dismissOnRun: true,
                    action: { run(key, value) }
                ))
                rank += 1
            }
        }
        return out
    }

    /// What choosing a row does: the same event a custom sidebar tap publishes.
    static func publishSelection(key: String, value: String) {
        CmuxEventBus.shared.publish(
            name: "sidebar.feed.action",
            category: "sidebar",
            source: "palette.item",
            payload: ["key": key, "value": value]
        )
    }
}
