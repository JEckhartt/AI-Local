import SwiftUI

struct ChatView: View {
    @EnvironmentObject var chat: ChatController
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var models: ModelManager
    @State private var input = ""
    @State private var showConversations = false
    @State private var showModels = false
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            messages
            composer
        }
        .background(Color(.systemBackground))
        .task { await chat.ensureModelLoaded() }
        .sheet(isPresented: $showConversations) { ConversationsView() }
        .sheet(isPresented: $showModels) { ModelsView() }
        .alert("Er ging iets mis", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(chat.errorMessage ?? "")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            IconButton(systemName: "line.3.horizontal", label: "Gesprekken") { showConversations = true }
            Spacer()
            Button { showModels = true } label: {
                HStack(spacing: 8) {
                    statusDot
                    Text(chat.activeModel?.displayName ?? "Geen model")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Capsule().fill(Color(.secondarySystemBackground)))
            }
            .accessibilityLabel("Model: \(chat.activeModel?.displayName ?? "geen"). Wijzig model")
            Spacer()
            IconButton(systemName: "square.and.pencil", label: "Nieuw gesprek") {
                chat.newConversation()
                input = ""
            }
            .disabled(chat.conversation.messages.isEmpty)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var statusDot: some View {
        switch chat.modelStatus {
        case .loading: ProgressView().scaleEffect(0.6).frame(width: 7, height: 7)
        case .ready: Circle().fill(Color.accentColor).frame(width: 7, height: 7)
        case .failed: Circle().fill(Color.red).frame(width: 7, height: 7)
        case .none: Circle().fill(Color(.systemGray3)).frame(width: 7, height: 7)
        }
    }

    // MARK: Messages

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if chat.conversation.messages.isEmpty {
                        emptyState
                    } else {
                        Text("Offline")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(chat.conversation.messages) { msg in
                        let isLast = msg.id == chat.conversation.messages.last?.id
                        MessageRow(message: msg,
                                   isStreaming: chat.isGenerating && isLast,
                                   isLast: isLast,
                                   showSpeed: settings.showSpeed,
                                   haptics: settings.haptics,
                                   onRegenerate: { chat.regenerate() })
                            .equatable()
                            .id(msg.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.conversation.messages.last?.content) { _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: chat.conversation.id) { _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 160)
            switch chat.modelStatus {
            case .loading:
                Text("Model laden…").font(.headline)
                Text("Dit duurt even bij de eerste vraag.").font(.subheadline).foregroundColor(.secondary)
            case .failed(let msg):
                Text("Model niet geladen").font(.headline)
                Text(msg).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
                Button("Opnieuw proberen") { chat.reloadForSettingsChange() }.padding(.top, 8)
            default:
                Text("Waarmee kan ik helpen?").font(.title3.weight(.semibold))
                Text("Alles blijft op je toestel.").font(.subheadline).foregroundColor(.secondary)
                if let notice = chat.contextNotice {
                    Text(notice).font(.footnote).foregroundColor(.secondary).padding(.top, 8)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Composer

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Vraag iets…", text: $input, axis: .vertical)
                .lineLimit(1...6)
                .font(.system(size: 16))
                .focused($inputFocused)
                .padding(.vertical, 10)
                .accessibilityLabel("Bericht")
            if chat.isGenerating {
                CircleButton(systemName: "stop.fill", label: "Stop genereren", enabled: true) { chat.stop() }
            } else {
                CircleButton(systemName: "arrow.up", label: "Verstuur", enabled: canSend) {
                    chat.send(input)
                    input = ""
                }
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(minHeight: 52)
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color(.separator), lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.activeModel != nil
    }
}

// MARK: - Components

struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .regular))
                .foregroundColor(.primary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }
}

struct CircleButton: View {
    let systemName: String
    let label: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: systemName == "stop.fill" ? 13 : 16, weight: .bold))
                .foregroundColor(Color(.systemBackground))
                .frame(width: 40, height: 40)
                .background(Circle().fill(enabled ? Color(.label) : Color(.systemGray4)))
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Takes plain values (no environment objects) so finished messages don't re-render
/// every time the streaming reply changes.
struct MessageRow: View, Equatable {
    let message: Message
    let isStreaming: Bool
    let isLast: Bool
    let showSpeed: Bool
    let haptics: Bool
    let onRegenerate: () -> Void
    @State private var copied = false

    static func == (a: MessageRow, b: MessageRow) -> Bool {
        a.message == b.message && a.isStreaming == b.isStreaming && a.isLast == b.isLast &&
        a.showSpeed == b.showSpeed && a.haptics == b.haptics
    }

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 56)
                Text(message.content)
                    .font(.system(size: 16))
                    .lineSpacing(2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemBackground)))
                    .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                let visible = ThinkFilter.visible(message.content)
                if visible.isEmpty && isStreaming {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text(ThinkFilter.isThinking(message.content) ? "Denkt na…" : "…")
                            .font(.system(size: 15)).foregroundColor(.secondary)
                    }
                } else {
                    MarkdownText(text: visible, showCursor: isStreaming)
                }
                if !isStreaming && !visible.isEmpty {
                    HStack(spacing: 4) {
                        Button {
                            UIPasteboard.general.string = visible
                            Haptics.tap(haptics)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 32, height: 32)
                        }
                        .accessibilityLabel("Kopieer")
                        if isLast {
                            Button { onRegenerate() } label: {
                                Image(systemName: "arrow.clockwise").frame(width: 32, height: 32)
                            }
                            .accessibilityLabel("Opnieuw genereren")
                        }
                        if showSpeed, let tps = message.tokensPerSecond, tps > 0 {
                            Text(String(format: "%.0f tok/s", tps)).padding(.leading, 6)
                        }
                    }
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
