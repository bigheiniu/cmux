import SwiftUI

/// One turn. Takes an immutable value only (snapshot boundary under the LazyVStack).
struct TurnRow: View, Equatable {
    let turn: DisplayTurn
    let highlighted: Bool
    /// Part of the value so a size change re-renders past `.equatable()`.
    var scale: CGFloat = 1

    var body: some View {
        switch turn.kind {
        case .mine:
            HStack {
                Spacer(minLength: 80)
                Text(turn.plain)
                    .textSelection(.enabled)
                    .lineSpacing(2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.accentColor.opacity(turn.dim ? 0.07 : 0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.8), lineWidth: highlighted ? 2 : 0)
                    )
                    .foregroundStyle(turn.dim ? .secondary : .primary)
            }
            .padding(.vertical, 2)
        case .agent:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(turn.blocks.enumerated()), id: \.offset) { _, block in
                    BlockView(block: block)
                }
            }
            .textSelection(.enabled)
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .note:
            Label {
                Text(turn.plain).lineLimit(1)
            } icon: {
                Image(systemName: "wrench.and.screwdriver").imageScale(.small)
            }
            .conversationFont(.caption)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BlockView: View {
    let block: DisplayTurn.Block

    var body: some View {
        switch block {
        case .paragraph(let s):
            Text(s).fixedSize(horizontal: false, vertical: true)
        case .heading(let s):
            Text(s).conversationFont(.headline).padding(.top, 4)
        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered && item.level == 0 ? "\(index + 1)." : "•")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Text(item.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.level) * 16)
                }
            }
        case .code(_, let text):
            ScrollView(.horizontal) {
                Text(text)
                    .conversationFont(.callout, design: .monospaced)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        case .table(let header, let rows):
            TableBlock(header: header, rows: rows)
        }
    }
}

struct TableBlock: View {
    let header: [AttributedString]
    let rows: [[AttributedString]]

    private var columns: Int { max(header.count, rows.map(\.count).max() ?? 0) }

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                ForEach(0..<columns, id: \.self) { c in
                    cell(header, c).conversationFont(.callout, weight: .semibold)
                }
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { c in
                        cell(row, c).conversationFont(.callout)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.025)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
    }

    private func cell(_ row: [AttributedString], _ c: Int) -> some View {
        Text(c < row.count ? row[c] : AttributedString(""))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 360, alignment: .leading)
    }
}

/// The [next] options: toggles plus Send.
struct NextCard: View {
    let options: [String]
    let selected: Set<Int>
    let sendState: RemoteConversationModel.SendState
    let onToggle: (Int) -> Void
    let onSend: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.nextTitle).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button { onToggle(index) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: selected.contains(index) ? "checkmark.square.fill" : "square")
                            .foregroundStyle(selected.contains(index) ? Color.accentColor : .secondary)
                        Text(option).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack {
                Button(L.sendSelected, action: onSend)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(selected.isEmpty || sendState == .sending)
                SendStatus(state: sendState, onRetry: onRetry)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}

struct SendStatus: View {
    let state: RemoteConversationModel.SendState
    let onRetry: () -> Void

    var body: some View {
        switch state {
        case .idle: EmptyView()
        case .sending: Text(L.sending).foregroundStyle(.secondary)
        case .done(.sent): Label(L.sent, systemImage: "checkmark").foregroundStyle(.secondary)
        case .done(.maybe): Text(L.maybeSent).foregroundStyle(.orange)
        case .done(.signInExpired): Text(L.signInExpired).foregroundStyle(.red)
        case .done(.failed(let reason, let retryable)):
            Text(L.notSent(reason)).foregroundStyle(.red)
            if retryable { Button(L.retry, action: onRetry) }
        }
    }
}

struct PendingBanner: View {
    let pending: PendingSummary?
    let onOpenTerminal: () -> Void

    private var detail: String? {
        guard let pending else { return nil }
        return pending.command ?? pending.title ?? pending.description
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.bubble.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(L.waitingTitle).font(.callout.weight(.semibold))
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            Button(L.openTerminal, action: onOpenTerminal).buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
    }
}

/// A message just sent, greyed until the transcript shows it.
struct EchoRow: View {
    let echo: PendingEcho.Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack {
                Spacer(minLength: 80)
                Text(echo.text)
                    .lineSpacing(2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.accentColor.opacity(0.07))
                    )
                    .foregroundStyle(.secondary)
            }
            Label(echo.queued ? L.queued : L.sending, systemImage: "clock")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

/// Follows the bottom while the reader is there and stops when they scroll up
/// (macOS 15+; content growth alone never changes it).
struct FollowBottomTracker: ViewModifier {
    @Binding var followBottom: Bool
    @Binding var newCount: Int

    private struct Geo: Equatable {
        var offset: CGFloat
        var content: CGFloat
        var container: CGFloat
        var fromBottom: CGFloat { content - (offset + container) }
    }

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: Geo.self) { g in
                Geo(offset: g.contentOffset.y, content: g.contentSize.height, container: g.containerSize.height)
            } action: { old, new in
                guard old.content == new.content, old.container == new.container else { return }
                let atBottom = new.fromBottom < 40
                if atBottom != followBottom { followBottom = atBottom }
                if atBottom { newCount = 0 }
            }
        } else {
            content
        }
    }
}
