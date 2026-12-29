import AppKit
import SwiftUI

/// Conversation mode for one remote Claude session: rendered turns, a jump
/// list of the owner's messages, the [next] options and a way back to the
/// terminal. Owns its polling: it starts on appear, stops on disappear and
/// restarts when the target changes.
@MainActor
public struct RemoteConversationView: View {
    private let target: RemoteConversationTarget
    private let onOpenTerminal: @MainActor () -> Void
    @State private var model: RemoteConversationModel
    @State private var currentMine: String?
    @State private var followBottom = true
    @FocusState private var focused: Bool

    private static let bottomID = "remoteConversation.bottom"

    public init(target: RemoteConversationTarget, onOpenTerminal: @escaping @MainActor () -> Void) {
        self.target = target
        self.onOpenTerminal = onOpenTerminal
        _model = State(initialValue: RemoteConversationModel(target: target))
    }

    public var body: some View {
        let model = model
        VStack(spacing: 0) {
            header
            Divider()
            if model.state == "waiting", model.hasPending {
                PendingBanner(pending: model.pending, onOpenTerminal: { onOpenTerminal() })
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if model.canLoadEarlier {
                            Button(L.loadEarlier) {
                                let anchor = model.turns.first?.id
                                followBottom = false
                                Task {
                                    await model.loadEarlier()
                                    if let anchor { proxy.scrollTo(anchor, anchor: .top) }
                                }
                            }
                            .disabled(model.loadingEarlier)
                            .frame(maxWidth: .infinity)
                        }
                        ForEach(model.turns) { turn in
                            TurnRow(turn: turn, highlighted: turn.id == currentMine).equatable().id(turn.id)
                        }
                        if !model.nextOptions.isEmpty {
                            NextCard(
                                options: model.nextOptions,
                                selected: model.selected,
                                sendState: model.sendState,
                                onToggle: { model.toggle($0) },
                                onSend: {
                                    followBottom = true
                                    currentMine = nil
                                    Task { await model.sendSelected() }
                                },
                                onRetry: { Task { await model.retry() } }
                            )
                        } else if model.sendState != .idle {
                            SendStatus(state: model.sendState, onRetry: { Task { await model.retry() } })
                        }
                        statusLine
                        Color.clear.frame(height: 1).id(Self.bottomID)
                    }
                    .padding(16)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard press.modifiers.contains(.option) else { return .ignored }
                    jump(press.key == .upArrow ? .up : .down, proxy: proxy)
                    return .handled
                }
                .onChange(of: model.tailRevision) {
                    if followBottom { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
                .onChange(of: jumpRequest) {
                    guard let request = jumpRequest else { return }
                    jumpRequest = nil
                    jump(request, proxy: proxy)
                }
                .onChange(of: menuPick) {
                    guard let id = menuPick else { return }
                    menuPick = nil
                    currentMine = id
                    followBottom = false
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard LinkPolicy.allows(url) else { return .discarded }
            NSWorkspace.shared.open(url)
            return .handled
        })
        .task(id: target) {
            model.reset(target)
            currentMine = nil
            followBottom = true
            focused = true
            await model.run()
        }
    }

    enum Direction { case up, down, latest }
    @State private var jumpRequest: Direction?
    @State private var menuPick: String?

    private func jump(_ direction: Direction, proxy: ScrollViewProxy) {
        let ids = model.mineIDs
        let target: String?
        switch direction {
        case .up: target = MineNavigator.previous(in: ids, from: currentMine)
        case .down: target = MineNavigator.next(in: ids, from: currentMine)
        case .latest: target = nil
        }
        currentMine = target
        followBottom = target == nil
        withAnimation(.easeOut(duration: 0.2)) {
            if let target { proxy.scrollTo(target, anchor: .top) } else { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(stateColor).frame(width: 8, height: 8)
            Text(target.sessionName).font(.headline).lineLimit(1)
            Text(stateLabel).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Menu {
                let mine = model.turns.filter { $0.kind == .mine && !$0.dim }.suffix(10).reversed()
                if mine.isEmpty { Text(L.noMessages) }
                ForEach(Array(mine)) { turn in
                    Button(turn.title) { menuPick = turn.id }
                }
            } label: {
                Label(L.myMessages, systemImage: "text.bubble")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button { jumpRequest = .up } label: { Image(systemName: "chevron.up") }
                .help(L.previousMine)
            Button { jumpRequest = .down } label: { Image(systemName: "chevron.down") }
                .help(L.nextMine)
            Button { jumpRequest = .latest } label: {
                Image(systemName: "arrow.down.to.line")
            }
            .help(L.latest)
            Button(L.terminal) { onOpenTerminal() }
                .help(L.terminalHelp)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var statusLine: some View {
        switch model.status {
        case .live:
            if model.turns.isEmpty { Text(L.empty).foregroundStyle(.secondary) }
        case .loading: ProgressView(L.loading).controlSize(.small)
        case .warming: Text(L.warming).foregroundStyle(.secondary)
        case .signInExpired: Text(L.signInExpired).foregroundStyle(.red)
        case .unreachable(let detail): Text(L.unreachable(detail)).foregroundStyle(.red)
        case .notFound: Text(L.notFound(target.sessionName)).foregroundStyle(.secondary)
        }
    }

    private var stateColor: Color {
        switch model.state {
        case "working": return .blue
        case "waiting": return .orange
        case "done": return .green
        default: return .secondary
        }
    }

    private var stateLabel: String {
        switch model.state {
        case "working": return L.stateWorking
        case "waiting": return L.stateWaiting
        case "done": return L.stateDone
        default: return L.stateIdle
        }
    }
}
