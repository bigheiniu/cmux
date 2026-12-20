import Foundation

/// `palette.set_items` / `palette.clear_items`: runtime rows an external tool
/// adds to the command palette's search (see ``CommandPaletteExternalItemStore``).
/// Choosing a row publishes `sidebar.feed.action {key, value}` on `cmux events`.
extension TerminalController {
    nonisolated func v2PaletteSetItems(params: [String: Any]) -> V2CallResult {
        guard let key = params["key"] as? String, CustomSidebarFeedStore.isValidKey(key) else {
            return v2PaletteInvalidKey()
        }
        var prefix = ""
        if let rawPrefix = params["prefix"] {
            guard let text = rawPrefix as? String,
                  let normalized = CommandPaletteExternalItemStore.normalizedPrefix(text) else {
                return .err(
                    code: "invalid_params",
                    message: String(
                        localized: "socket.palette.items.invalidPrefix",
                        defaultValue: "palette.set_items prefix must be 1-8 letters or digits, and not \"w\"."
                    ),
                    data: nil
                )
            }
            prefix = normalized
        }
        guard let group = CommandPaletteExternalItemStore.group(
            key: key,
            label: params["label"] as? String,
            items: params["items"],
            prefix: prefix,
            isDefault: (params["default"] as? Bool) ?? false
        ) else {
            return .err(
                code: "invalid_params",
                message: String(
                    localized: "socket.palette.items.invalid",
                    defaultValue: "palette.set_items needs items: an array of objects with a title and a string value."
                ),
                data: ["max_items": CommandPaletteExternalItemStore.maxItemsPerGroup]
            )
        }
        guard CommandPaletteExternalItemStore.shared.set(group) else {
            return .err(
                code: "limit_exceeded",
                message: String(
                    localized: "socket.palette.items.tooManyGroups",
                    defaultValue: "Too many palette item groups; clear some first."
                ),
                data: ["max_groups": CommandPaletteExternalItemStore.maxGroups]
            )
        }
        return .ok(["key": key, "count": group.items.count])
    }

    nonisolated func v2PaletteClearItems(params: [String: Any]) -> V2CallResult {
        let key = params["key"] as? String
        if let key, !CustomSidebarFeedStore.isValidKey(key) {
            return v2PaletteInvalidKey()
        }
        return .ok(["cleared": CommandPaletteExternalItemStore.shared.remove(key)])
    }

    private nonisolated func v2PaletteInvalidKey() -> V2CallResult {
        .err(
            code: "invalid_params",
            message: String(
                localized: "socket.sidebar.feed.invalidKey",
                defaultValue: "Feed key must be 1-128 letters, digits, '.', '-' or '_'."
            ),
            data: nil
        )
    }
}
