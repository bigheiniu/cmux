import AppKit
import SwiftUI

/// The message box. Owns the draft so typing re-renders only this view, not
/// the transcript above it.
struct ComposerBar: View {
    let model: RemoteConversationModel
    @Binding var typedAhead: String
    var focused: FocusState<Bool>.Binding
    let onOpenTerminal: @MainActor () -> Void
    let onJump: (RemoteConversationView.Direction) -> Void
    let onSent: () -> Void
    @State private var draft = ""
    @State private var lastSubmitted: ComposerPolicy.Submitted?

    private var composerCheck: ComposerPolicy.Check {
        ComposerPolicy.check(draft, pending: model.state == "waiting" && model.hasPending)
    }

    var body: some View {
        let check = composerCheck
        let canSend = isSendable(check) && model.sendState != .sending
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(L.messagePlaceholder, text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...10)
                    .focused(focused)
                    .onSubmit { submit() }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard press.modifiers.contains(.option) else { return .ignored }
                        onJump(press.key == .upArrow ? .up : .down)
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
                    .strokeBorder(focused.wrappedValue ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.10))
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
        .onChange(of: typedAhead, initial: true) {
            guard !typedAhead.isEmpty else { return }
            draft += typedAhead
            typedAhead = ""
        }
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
        onSent()
        Task {
            let keep = await model.sendMessage(text)
            if keep, draft.isEmpty { draft = sent }
            focused.wrappedValue = true
        }
    }
}

