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
    private let focus: RemoteConversationFocus?
    @State private var model: RemoteConversationModel
    @State private var newCount = 0
    @State private var currentMine: String?
    @State private var followBottom = true
    @FocusState private var focused: Bool
    @FocusState private var composerFocused: Bool
    @State private var draft = ""
    @State private var lastSubmitted: ComposerPolicy.Submitted?

    private static let bottomID = "remoteConversation.bottom"

    public init(
        target: RemoteConversationTarget,
        focus: RemoteConversationFocus? = nil,
        onOpenTerminal: @escaping @MainActor () -> Void
    ) {
        self.target = target
        self.focus = focus
        self.onOpenTerminal = onOpenTerminal
        _model = State(initialValue: RemoteConversationModel(target: target))
    }

    public var body: some View {
        let model = model
        VStack(spacing: 0) {
            header
                .background(.bar)
                .overlay(alignment: .bottom) { Divider().opacity(0.6) }
            if model.state == "waiting", model.hasPending {
                PendingBanner(pending: model.pending, onOpenTerminal: { onOpenTerminal() })
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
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
                        offlineBanner
                        ForEach(model.turns) { turn in
                            TurnRow(turn: turn, highlighted: turn.id == currentMine).equatable().id(turn.id)
                        }
                        ForEach(model.echoes) { echo in
                            EchoRow(echo: echo)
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
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                    .frame(maxWidth: 860)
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
                .onKeyPress(characters: .alphanumerics, phases: .down) { press in
                    // Typing in the transcript starts a message.
                    guard press.modifiers.isEmpty || press.modifiers == .shift else { return .ignored }
                    draft += press.characters
                    composerFocused = true
                    return .handled
                }
                .onChange(of: model.tailRevision) {
                    if followBottom { proxy.scrollTo(Self.bottomID, anchor: .bottom) } else { newCount += 1 }
                }
                .onChange(of: model.echoes.count) {
                    if followBottom { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
                .modifier(FollowBottomTracker(followBottom: $followBottom, newCount: $newCount))
                .overlay(alignment: .bottomTrailing) {
                    if !followBottom {
                        Button { jump(.latest, proxy: proxy) } label: {
                            Label(newCount > 0 ? L.newMessages(newCount) : L.latest, systemImage: "arrow.down")
                                .font(.callout.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(.regularMaterial))
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
                                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                        }
                        .buttonStyle(.plain)
                        .padding(16)
                        .transition(.opacity)
                    }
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
            composer
        }
        .background(Color(nsColor: .textBackgroundColor))
        .opacity(focus?.isActive == false ? 0.6 : 1)
        .animation(.easeOut(duration: 0.15), value: focus?.isActive)
        .environment(\.openURL, OpenURLAction { url in
            guard LinkPolicy.allows(url) else { return .discarded }
            NSWorkspace.shared.open(url)
            return .handled
        })
        .task(id: target) {
            model.reset(target)
            currentMine = nil
            followBottom = true
            draft = ""
            composerFocused = true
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
        if target == nil { newCount = 0 }
        withAnimation(.easeOut(duration: 0.2)) {
            if let target { proxy.scrollTo(target, anchor: .top) } else { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
        }
    }

    @ViewBuilder private var offlineBanner: some View {
        if !model.turns.isEmpty, model.status != .live, model.status != .loading {
            TimelineView(.periodic(from: .now, by: 2)) { context in
                if ConnectionBanner.isStale(lastUpdate: model.lastUpdate, now: context.date.timeIntervalSince1970),
                   let last = model.lastUpdate {
                    Label(
                        L.offline(Date(timeIntervalSince1970: last).formatted(date: .omitted, time: .standard)),
                        systemImage: "wifi.exclamationmark"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.orange.opacity(0.12)))
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var composerCheck: ComposerPolicy.Check {
        ComposerPolicy.check(draft, pending: model.state == "waiting" && model.hasPending)
    }

    private var composer: some View {
        let check = composerCheck
        let canSend = isSendable(check) && model.sendState != .sending
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(L.messagePlaceholder, text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...10)
                    .focused($composerFocused)
                    .onSubmit { submit() }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard press.modifiers.contains(.option) else { return .ignored }
                        jumpRequest = press.key == .upArrow ? .up : .down
                        return .handled
                    }
                    .padding(.vertical, 6)
                if ComposerPolicy.showsStop(state: model.state, draft: draft) {
                    Button { Task { await model.stop() } } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 24))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.primary.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .help(L.stop)
                    .accessibilityLabel(L.stop)
                } else {
                    Button { submit() } label: {
                        Image(systemName: model.sendState == .sending ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                            .font(.system(size: 24))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSend)
                    .help(L.send)
                    .accessibilityLabel(L.send)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.08), radius: 6, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(composerFocused ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.10))
            )
            switch check {
            case .needsTerminal(.slashCommand):
                hint(L.slashInTerminal, terminal: true)
            case .needsTerminal(.pendingPrompt):
                hint(L.pendingInTerminal, terminal: true)
            case .tooLong:
                hint(L.tooLong, terminal: false)
            case .send, .empty:
                EmptyView()
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .frame(maxWidth: 860)
        .frame(maxWidth: .infinity)
    }

    private func hint(_ text: String, terminal: Bool) -> some View {
        HStack(spacing: 8) {
            Text(text).font(.caption).foregroundStyle(.secondary)
            if terminal {
                Button(L.openTerminal) { onOpenTerminal() }.buttonStyle(.link).font(.caption)
            }
        }
    }

    private func isSendable(_ check: ComposerPolicy.Check) -> Bool {
        if case .send = check { return true }
        return false
    }

    private func submit() {
        guard case .send(let text) = composerCheck, model.sendState != .sending else { return }
        let now = Date().timeIntervalSince1970
        guard !ComposerPolicy.isRepeat(text, last: lastSubmitted, now: now) else {
            draft = ""
            return
        }
        lastSubmitted = .init(text: text, at: now)
        let sent = draft
        draft = ""
        // AppKit's field editor (and an input method committing its text) can
        // write the old text back after Return; clear again once it settles.
        DispatchQueue.main.async { if draft == sent { draft = "" } }
        followBottom = true
        currentMine = nil
        Task {
            let keep = await model.sendMessage(text)
            if keep, draft.isEmpty { draft = sent }
            composerFocused = true
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(target.sessionName).font(.headline).lineLimit(1)
            HStack(spacing: 5) {
                Circle().fill(stateColor).frame(width: 6, height: 6)
                Text(stateLabel)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(stateColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(stateColor.opacity(0.12)))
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
            Divider().frame(height: 16)
            Button { onOpenTerminal() } label: {
                Label(L.terminal, systemImage: "apple.terminal")
            }
            .help(L.terminalHelp)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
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
