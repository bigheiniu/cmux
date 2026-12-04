import Foundation

/// `sidebar.feed.*` and `sidebar.statusbar.set`: the data and action channel
/// between external tools and custom sidebars.
///
/// - `sidebar.feed.set {key, value}` stores any JSON value; sidebars read it
///   as `feeds.<key>`.
/// - `sidebar.feed.clear {key?}` removes one feed, or all of them.
/// - `sidebar.feed.emit {key, value?}` is the reverse direction: a sidebar tap
///   calls it, and the pushing tool receives a `sidebar.feed.action` event on
///   `cmux events`.
/// - `sidebar.statusbar.set {name, height?}` renders a custom sidebar file as
///   a strip along the bottom of the window; an empty name hides it.
extension TerminalController {
    nonisolated func v2SidebarFeedSet(params: [String: Any]) -> V2CallResult {
        guard let key = params["key"] as? String, CustomSidebarFeedStore.isValidKey(key) else {
            return v2SidebarFeedInvalidKey()
        }
        guard let raw = params["value"] else {
            return .err(
                code: "invalid_params",
                message: String(localized: "socket.sidebar.feed.missingValue", defaultValue: "sidebar.feed.set requires a value."),
                data: nil
            )
        }
        let size = (try? JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed]))?.count ?? Int.max
        guard size <= CustomSidebarFeedStore.maxValueBytes else {
            return .err(
                code: "invalid_params",
                message: String(localized: "socket.sidebar.feed.tooLarge", defaultValue: "Feed value is too large."),
                data: ["max_bytes": CustomSidebarFeedStore.maxValueBytes, "bytes": size]
            )
        }
        let value = CustomSidebarFeedStore.swiftValue(fromJSONObject: raw)
        guard CustomSidebarFeedStore.shared.set(key, value: value) else {
            return .err(
                code: "limit_exceeded",
                message: String(localized: "socket.sidebar.feed.tooMany", defaultValue: "Too many sidebar feeds; clear some first."),
                data: ["max_keys": CustomSidebarFeedStore.maxKeys]
            )
        }
        return .ok(["key": key, "bytes": size])
    }

    nonisolated func v2SidebarFeedClear(params: [String: Any]) -> V2CallResult {
        let key = params["key"] as? String
        if let key, !CustomSidebarFeedStore.isValidKey(key) {
            return v2SidebarFeedInvalidKey()
        }
        return .ok(["cleared": CustomSidebarFeedStore.shared.remove(key)])
    }

    nonisolated func v2SidebarFeedEmit(params: [String: Any]) -> V2CallResult {
        guard let key = params["key"] as? String, CustomSidebarFeedStore.isValidKey(key) else {
            return v2SidebarFeedInvalidKey()
        }
        CmuxEventBus.shared.publish(
            name: "sidebar.feed.action",
            category: "sidebar",
            source: "sidebar.feed",
            payload: ["key": key, "value": params["value"] ?? NSNull()]
        )
        return .ok(["key": key])
    }

    nonisolated func v2SidebarStatusBarSet(params: [String: Any]) -> V2CallResult {
        let name = (params["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let height: Double? = (params["height"] as? NSNumber)?.doubleValue
            ?? (params["height"] as? String).flatMap(Double.init)
        let clamped = height.map {
            min(CustomStatusBarDefaults.heightRange.upperBound, max(CustomStatusBarDefaults.heightRange.lowerBound, $0))
        }
        v2MainSync {
            let defaults = UserDefaults.standard
            defaults.set(name, forKey: CustomStatusBarDefaults.sidebarNameKey)
            if let clamped {
                defaults.set(clamped, forKey: CustomStatusBarDefaults.heightKey)
            }
        }
        return .ok(["name": name, "height": clamped.map { $0 as Any } ?? NSNull()])
    }

    private nonisolated func v2SidebarFeedInvalidKey() -> V2CallResult {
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
