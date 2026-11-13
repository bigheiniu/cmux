import CmuxWorkspaces
import Darwin
import Foundation

/// Sorts a remote host's mirrored tmux sessions into sidebar workspace groups.
///
/// The rules come from a plain-text file on the remote host (configured per host
/// under `remoteTmux.sessionGroups` in the global cmux.json). Line format:
///
///     <folder>[/<subfolder>...]: <session name or glob> ...
///
/// `#` starts a comment. An exact session name wins over any glob; otherwise the
/// first line whose glob matches wins. Sessions that match nothing land in the
/// ungrouped folder. Sidebar groups are flat, so a nested folder path is shown
/// as one group named by the whole path (`agentic-RL/代码`).
struct RemoteTmuxSessionGroupRules: Sendable, Equatable {
    struct Rule: Sendable, Equatable {
        let folder: String
        let patterns: [String]
    }

    let rules: [Rule]

    init(rules: [Rule]) {
        self.rules = rules
    }

    init(parsing text: String) {
        var parsed: [Rule] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard let colon = line.firstIndex(of: ":") else { continue }
            let folder = line[..<colon]
                .split(separator: "/")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "/")
            guard !folder.isEmpty else { continue }
            let patterns = line[line.index(after: colon)...]
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
                .map(String.init)
            parsed.append(Rule(folder: folder, patterns: patterns))
        }
        rules = parsed
    }

    var isEmpty: Bool { rules.isEmpty }

    /// The folder a session belongs to, or nil when no rule matches it.
    func folder(forSession name: String) -> String? {
        if let exact = rules.first(where: { $0.patterns.contains(name) }) {
            return exact.folder
        }
        return rules.first(where: { rule in
            rule.patterns.contains { Self.globMatches(pattern: $0, name: name) }
        })?.folder
    }

    static func globMatches(pattern: String, name: String) -> Bool {
        fnmatch(pattern, name, 0) == 0
    }

    static var ungroupedFolderName: String {
        String(localized: "remoteTmux.sessionGroups.ungrouped", defaultValue: "Ungrouped")
    }

    /// Stable group identity so re-attaching a host reuses its groups.
    static func groupExternalID(destination: String, folder: String) -> String {
        "remoteTmux.sessionGroup:\(destination):\(folder)"
    }

    /// The remote argv that prints the rules file. The transport single-quotes
    /// every argument, so a leading `~/` would not expand; the SSH session
    /// starts in the remote home directory, so the home-relative path is used.
    static func catCommand(remotePath: String) -> [String] {
        var path = remotePath
        if path == "~" {
            path = "."
        } else if path.hasPrefix("~/") {
            path = String(path.dropFirst(2))
        }
        return ["cat", "--", path]
    }
}

/// Process-wide copy of `remoteTmux.sessionGroups` (host destination -> remote
/// rules file path), published on every config load like
/// ``RemoteTmuxBrokerSnapshot``.
final class RemoteTmuxSessionGroupConfigSnapshot: @unchecked Sendable {
    static let shared = RemoteTmuxSessionGroupConfigSnapshot()

    private let lock = NSLock()
    private var rulesPathByHost: [String: String] = [:]

    func update(_ paths: [String: String]) {
        lock.lock()
        rulesPathByHost = paths
        lock.unlock()
    }

    func rulesPath(forDestination destination: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let path = rulesPathByHost[destination]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (path?.isEmpty ?? true) ? nil : path
    }
}

@MainActor
extension RemoteTmuxController {
    /// Fetches the host's rules file when `remoteTmux.sessionGroups` names one.
    /// Best effort: a missing file or failed read leaves sessions ungrouped and
    /// never blocks the attach.
    func loadSessionGroupRules(host: RemoteTmuxHost) async {
        guard let path = RemoteTmuxSessionGroupConfigSnapshot.shared
            .rulesPath(forDestination: host.destination) else {
            sessionGroupRulesByHost[host.connectionHash] = nil
            return
        }
        do {
            let result = try await transport(for: host)
                .run(RemoteTmuxSessionGroupRules.catCommand(remotePath: path))
            guard result.exitCode == 0 else {
                Self.logger.info("session group rules unreadable on \(host.destination, privacy: .public): \(result.stderr, privacy: .public)")
                return
            }
            sessionGroupRulesByHost[host.connectionHash] = RemoteTmuxSessionGroupRules(parsing: result.stdout)
        } catch {
            Self.logger.info("session group rules fetch failed on \(host.destination, privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }

    /// Files a freshly mirrored session's workspace into its rules folder,
    /// creating the folder's group (keyed by a stable external id) on first use.
    func assignSessionGroup(
        workspaceId: UUID,
        host: RemoteTmuxHost,
        sessionName: String,
        in tabManager: TabManager
    ) {
        guard let rules = sessionGroupRulesByHost[host.connectionHash], !rules.isEmpty else { return }
        let folder = rules.folder(forSession: sessionName) ?? RemoteTmuxSessionGroupRules.ungroupedFolderName
        let externalID = RemoteTmuxSessionGroupRules.groupExternalID(destination: host.destination, folder: folder)
        if let group = tabManager.workspaceGroups.first(where: { $0.externalID == externalID }) {
            tabManager.addWorkspaceToGroup(workspaceId: workspaceId, groupId: group.id, placement: .end)
            return
        }
        guard let groupId = tabManager.createWorkspaceGroup(
            name: folder,
            childWorkspaceIds: [workspaceId],
            selectAnchor: false,
            collapseSidebarSelection: false,
            externalID: externalID
        ) else { return }
        tabManager.setWorkspaceGroupCollapsed(groupId: groupId, isCollapsed: true)
        sortSessionGroups(host: host, rules: rules, in: tabManager)
    }

    /// Keeps a host's groups in the rules file's folder order (ungrouped last),
    /// reusing the slots those groups already occupy in the sidebar.
    private func sortSessionGroups(host: RemoteTmuxHost, rules: RemoteTmuxSessionGroupRules, in tabManager: TabManager) {
        let prefix = RemoteTmuxSessionGroupRules.groupExternalID(destination: host.destination, folder: "")
        let groups = tabManager.workspaceGroups
        let slots = groups.indices.filter { groups[$0].externalID?.hasPrefix(prefix) == true }
        let rank: (WorkspaceGroup) -> Int = { group in
            let folder = group.externalID.map { String($0.dropFirst(prefix.count)) }
            return rules.rules.firstIndex(where: { $0.folder == folder }) ?? Int.max
        }
        let desired = slots.map { groups[$0] }.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element.id)
        for (slot, groupId) in zip(slots, desired) {
            tabManager.moveWorkspaceGroup(groupId: groupId, toIndex: slot)
        }
    }
}
