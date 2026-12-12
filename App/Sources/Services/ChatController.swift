import Foundation
import SwiftUI

@MainActor
final class ChatController: ObservableObject {
    enum ModelStatus: Equatable {
        case none
        case loading
        case ready
        case failed(String)
    }

    @Published var conversation = Conversation()
    @Published private(set) var isGenerating = false
    @Published private(set) var modelStatus: ModelStatus = .none
    @Published var errorMessage: String?
    @Published private(set) var contextNotice: String?

    let store: ConversationStore
    let settings: AppSettings
    let models: ModelManager
    private var generationTask: Task<Void, Never>?

    init(store: ConversationStore, settings: AppSettings, models: ModelManager) {
        self.store = store
        self.settings = settings
        self.models = models
    }

    var activeModel: LocalModel? {
        models.installed.first { $0.fileName == settings.activeModelFile } ?? models.installed.first
    }

    // MARK: Model

    func ensureModelLoaded() async {
        guard let model = activeModel else { modelStatus = .none; return }
        if settings.activeModelFile != model.fileName { settings.activeModelFile = model.fileName }
        if modelStatus == .ready, LlamaEngine.shared.currentPath == model.url.path { return }
        modelStatus = .loading
        do {
            try await LlamaEngine.shared.load(path: model.url.path, contextLength: settings.contextLength)
            let effective = LlamaEngine.shared.effectiveContextLength
            contextNotice = effective < settings.contextLength
                ? "Geheugen beperkt: context verlaagd naar \(effective) tokens."
                : nil
            modelStatus = .ready
        } catch {
            modelStatus = .failed(error.localizedDescription)
        }
    }

    func selectModel(_ m: LocalModel) {
        stop()
        settings.activeModelFile = m.fileName
        modelStatus = .none
        Task { await ensureModelLoaded() }
    }

    func reloadForSettingsChange() {
        stop()
        modelStatus = .none
        Task { await ensureModelLoaded() }
    }

    // MARK: Conversations

    func newConversation() {
        stop()
        conversation = Conversation()
    }

    func open(_ c: Conversation) {
        stop()
        conversation = c
    }

    // MARK: Generation

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating else { return }
        Haptics.tap(settings.haptics)
        if conversation.messages.isEmpty {
            conversation.title = String(trimmed.prefix(48))
        }
        conversation.messages.append(Message(role: .user, content: trimmed))
        generate()
    }

    func regenerate() {
        guard !isGenerating, conversation.messages.last?.role == .assistant else { return }
        conversation.messages.removeLast()
        generate()
    }

    func stop() {
        generationTask?.cancel()
        LlamaEngine.shared.cancel()
    }

    private func generate() {
        conversation.updatedAt = Date()
        store.upsert(conversation)
        isGenerating = true
        errorMessage = nil

        conversation.messages.append(Message(role: .assistant, content: ""))
        let replyIndex = conversation.messages.count - 1
        let convoID = conversation.id

        generationTask = Task {
            var reply = Message(role: .assistant, content: "")
            var lastFlush = Date.distantPast
            await ensureModelLoaded()
            guard modelStatus == .ready else {
                if case .failed(let msg) = modelStatus { errorMessage = msg } else { errorMessage = "Geen model beschikbaar." }
                finish(convoID: convoID, replyIndex: replyIndex, reply: nil)
                return
            }

            var system = settings.systemPrompt
            if let suffix = activeModel?.catalog?.systemSuffix { system += " " + suffix }
            var prompt: [PromptMessage] = []
            if !system.trimmingCharacters(in: .whitespaces).isEmpty {
                prompt.append(PromptMessage(role: "system", content: system))
            }
            for m in conversation.messages.dropLast() {
                let content = m.role == .assistant ? ThinkFilter.visible(m.content) : m.content
                prompt.append(PromptMessage(role: m.role.rawValue, content: content))
            }
            let params = GenerationParams(temperature: Float(settings.temperature), contextLength: settings.contextLength)

            do {
                for try await event in LlamaEngine.shared.generate(messages: prompt, params: params) {
                    if Task.isCancelled { break }
                    switch event {
                    case .token(let t):
                        reply.content += t
                        // Throttle UI updates: re-rendering per token makes the UI stutter.
                        let now = Date()
                        if now.timeIntervalSince(lastFlush) >= 0.1,
                           conversation.id == convoID, replyIndex < conversation.messages.count {
                            lastFlush = now
                            conversation.messages[replyIndex].content = reply.content
                        }
                    case .finished(let tps):
                        reply.tokensPerSecond = tps
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            finish(convoID: convoID, replyIndex: replyIndex, reply: reply)
        }
    }

    private func finish(convoID: UUID, replyIndex: Int, reply: Message?) {
        isGenerating = false
        guard conversation.id == convoID, replyIndex < conversation.messages.count else { return }
        if let reply, !reply.content.isEmpty {
            conversation.messages[replyIndex] = reply
            Haptics.success(settings.haptics)
        } else {
            conversation.messages.remove(at: replyIndex)
        }
        conversation.updatedAt = Date()
        store.upsert(conversation)
    }
}
