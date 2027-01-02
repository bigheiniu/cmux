import CoreGraphics

/// Per-pane text size for the conversation view (A− / A+ in the header).
enum FontScale {
    static let steps: [CGFloat] = [0.85, 1, 1.15, 1.3, 1.5, 1.75, 2]

    enum Style { case caption2, caption, callout, body, headline, title3 }

    static func larger(than scale: CGFloat) -> CGFloat { 1 }
    static func smaller(than scale: CGFloat) -> CGFloat { 1 }
    static func sanitized(_ value: Double) -> CGFloat { 1 }
    static func defaultsKey(session: String) -> String { "" }
    static func size(_ style: Style, scale: CGFloat) -> CGFloat { 0 }
}
