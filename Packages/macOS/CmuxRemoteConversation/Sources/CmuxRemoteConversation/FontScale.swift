import CoreGraphics
import SwiftUI

/// Per-pane text size for the conversation view (A− / A+ in the header).
enum FontScale {
    static let steps: [CGFloat] = [0.85, 1, 1.15, 1.3, 1.5, 1.75, 2]

    /// macOS text-style point sizes at 100%.
    enum Style {
        case caption2, caption, callout, body, headline, title3

        var baseSize: CGFloat {
            switch self {
            case .caption2: 10
            case .caption: 10.5
            case .callout: 12
            case .body, .headline: 13
            case .title3: 15
            }
        }
    }

    static func larger(than scale: CGFloat) -> CGFloat {
        steps.first { $0 > scale + 0.001 } ?? steps[steps.count - 1]
    }

    static func smaller(than scale: CGFloat) -> CGFloat {
        steps.last { $0 < scale - 0.001 } ?? steps[0]
    }

    static func sanitized(_ value: Double) -> CGFloat {
        guard value > 0, value.isFinite else { return 1 }
        return min(max(CGFloat(value), steps[0]), steps[steps.count - 1])
    }

    static func defaultsKey(session: String) -> String { "remoteConversation.fontScale.\(session)" }

    static func size(_ style: Style, scale: CGFloat) -> CGFloat { style.baseSize * scale }
}

extension EnvironmentValues {
    @Entry var conversationFontScale: CGFloat = 1
}

extension View {
    /// A text style at the pane's chosen size.
    func conversationFont(
        _ style: FontScale.Style,
        weight: Font.Weight? = nil,
        design: Font.Design = .default
    ) -> some View {
        modifier(ConversationFontModifier(style: style, weight: weight, design: design))
    }
}

private struct ConversationFontModifier: ViewModifier {
    let style: FontScale.Style
    let weight: Font.Weight?
    let design: Font.Design
    @Environment(\.conversationFontScale) private var scale

    func body(content: Content) -> some View {
        content.font(.system(
            size: FontScale.size(style, scale: scale),
            weight: weight ?? (style == .headline ? .semibold : .regular),
            design: design
        ))
    }
}
