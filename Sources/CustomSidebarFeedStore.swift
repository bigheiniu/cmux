import CmuxSwiftRender
import Foundation

/// Named JSON values that external tools push into custom sidebars.
///
/// A custom sidebar has no filesystem, network, or process access, so a
/// helper that owns remote state (a remote tmux tree, host metrics) pushes it
/// with `sidebar.feed.set`; every custom sidebar and the custom status bar
/// then read it as `feeds.<key>` in their data context. Values live only in
/// memory and vanish on relaunch; the pushing tool re-sends them.
final class CustomSidebarFeedStore: @unchecked Sendable {
    static let shared = CustomSidebarFeedStore()

    /// Bounds keep a misbehaving pusher from growing the per-second sidebar
    /// data context without limit.
    static let maxKeys = 64
    static let maxValueBytes = 512 * 1024
    static let maxKeyLength = 128

    private let lock = NSLock()
    private var values: [String: SwiftValue] = [:]

    /// Stores `value` under `key`. Returns `false` when `key` is new and the
    /// store is already at ``maxKeys``.
    func set(_ key: String, value: SwiftValue) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if values[key] == nil, values.count >= Self.maxKeys {
            return false
        }
        values[key] = value
        return true
    }

    /// Removes one key, or every key when `key` is nil. Returns how many were removed.
    @discardableResult
    func remove(_ key: String?) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let key else {
            let count = values.count
            values.removeAll()
            return count
        }
        return values.removeValue(forKey: key) == nil ? 0 : 1
    }

    func snapshot() -> [String: SwiftValue] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }

    static func isValidKey(_ key: String) -> Bool {
        guard !key.isEmpty, key.count <= maxKeyLength else { return false }
        return key.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "-" || scalar == "_"
        }
    }

    /// Converts a `JSONSerialization` object tree into interpreter values.
    static func swiftValue(fromJSONObject object: Any) -> SwiftValue {
        switch object {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            if CFNumberIsFloatType(number) {
                return .double(number.doubleValue)
            }
            return .int(number.intValue)
        case let string as String:
            return .string(string)
        case let array as [Any]:
            return .array(array.map(swiftValue(fromJSONObject:)))
        case let dictionary as [String: Any]:
            return .object(dictionary.mapValues(swiftValue(fromJSONObject:)))
        default:
            return .null
        }
    }
}

/// UserDefaults keys for the window-bottom custom status bar.
enum CustomStatusBarDefaults {
    /// Base name of a file in `~/.config/cmux/sidebars/` rendered as the status
    /// bar; empty hides the bar.
    static let sidebarNameKey = "customStatusBar.sidebarName"
    /// Bar height in points.
    static let heightKey = "customStatusBar.height"
    static let defaultHeight = 44.0
    static let heightRange = 18.0...240.0
}
