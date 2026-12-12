import Foundation
import os
import llama

struct GenerationParams {
    var temperature: Float
    var contextLength: Int
    var maxNewTokens: Int = 2048
}

struct PromptMessage {
    let role: String   // "system", "user", "assistant"
    let content: String
}

enum EngineError: LocalizedError {
    case modelLoadFailed
    case contextFailed
    case notEnoughMemory(model: Int64, available: Int64)
    case noModel
    case tokenizeFailed
    case decodeFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed: return "Het model kon niet geladen worden. Mogelijk is het bestand beschadigd of te groot voor het geheugen."
        case .contextFailed: return "Er is niet genoeg geheugen voor dit model met deze contextlengte."
        case .notEnoughMemory(let model, let available):
            return "Dit model (\(Format.bytes(model))) past niet in het geheugen dat iOS deze app geeft (\(Format.bytes(available))). Kies een kleiner model, zoals Qwen3 1.7B."
        case .noModel: return "Er is geen model geladen."
        case .tokenizeFailed: return "De tekst kon niet verwerkt worden."
        case .decodeFailed(let c): return "Fout tijdens het genereren (code \(c))."
        }
    }
}

enum GenerationEvent {
    case token(String)
    case finished(tokensPerSecond: Double)
}

/// Thin wrapper around the llama.cpp C API. All llama calls run on one serial queue.
final class LlamaEngine: @unchecked Sendable {
    static let shared = LlamaEngine()

    private let queue = DispatchQueue(label: "ailocal.llama", qos: .userInitiated)
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var vocab: OpaquePointer?
    private var loadedPath: String?
    private var loadedContextLength: Int = 0
    /// Context actually used after fitting into memory.
    private(set) var effectiveContextLength: Int = 0
    private var cachedTokens: [llama_token] = []

    private let cancelLock = NSLock()
    private var generationID = 0

    private func bumpGeneration() -> Int {
        cancelLock.lock(); defer { cancelLock.unlock() }
        generationID += 1
        return generationID
    }

    private func isCancelled(_ id: Int) -> Bool {
        cancelLock.lock(); defer { cancelLock.unlock() }
        return generationID != id
    }

    private init() {
        llama_backend_init()
        llama_log_set({ _, _, _ in }, nil)
    }

    var currentPath: String? { queue.sync { loadedPath } }

    // MARK: Loading

    func load(path: String, contextLength: Int) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.loadSync(path: path, contextLength: contextLength)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func loadSync(path: String, contextLength: Int) throws {
        if loadedPath == path, loadedContextLength == contextLength, context != nil { return }
        unloadSync()

        // Fit the model and KV cache into what iOS actually allows this app.
        let fileSize = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
        let available = MemoryInfo.available
        var effectiveContext = contextLength
        if available > 0 {
            let headroom: Int64 = 400_000_000
            if fileSize + headroom > available {
                throw EngineError.notEnoughMemory(model: fileSize, available: available)
            }
            // Rough KV-cache cost per token, scaled from model size (~150 KB/token for a 4B Q4 model).
            let perToken = max(fileSize / 16_000, 40_000)
            let fits = Int((available - fileSize - headroom) / perToken)
            effectiveContext = max(512, min(contextLength, fits / 256 * 256))
        }

        var mparams = llama_model_default_params()
        mparams.n_gpu_layers = 999
        guard let m = llama_model_load_from_file(path, mparams) else { throw EngineError.modelLoadFailed }

        var cparams = llama_context_default_params()
        let trainCtx = Int(llama_model_n_ctx_train(m))
        let nCtx = trainCtx > 0 ? min(effectiveContext, trainCtx) : effectiveContext
        cparams.n_ctx = UInt32(nCtx)
        cparams.n_batch = 512
        cparams.n_ubatch = 512
        let threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        cparams.n_threads = threads
        cparams.n_threads_batch = threads
        guard let c = llama_init_from_model(m, cparams) else {
            llama_model_free(m)
            throw EngineError.contextFailed
        }
        model = m
        context = c
        vocab = llama_model_get_vocab(m)
        loadedPath = path
        loadedContextLength = contextLength
        effectiveContextLength = nCtx
        cachedTokens = []
    }

    func unload() {
        queue.async { self.unloadSync() }
    }

    private func unloadSync() {
        if let c = context { llama_free(c) }
        if let m = model { llama_model_free(m) }
        context = nil
        model = nil
        vocab = nil
        loadedPath = nil
        cachedTokens = []
    }

    // MARK: Generation

    func cancel() { _ = bumpGeneration() }

    private func cancel(only id: Int) {
        cancelLock.lock(); defer { cancelLock.unlock() }
        if generationID == id { generationID += 1 }
    }

    func generate(messages: [PromptMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error> {
        let id = bumpGeneration()
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] reason in
                if case .cancelled = reason { self?.cancel(only: id) }
            }
            queue.async {
                do {
                    try self.generateSync(id: id, messages: messages, params: params) { event in
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func generateSync(id: Int, messages: [PromptMessage], params: GenerationParams, emit: (GenerationEvent) -> Void) throws {
        guard let ctx = context, let model = model, let vocab = vocab else { throw EngineError.noModel }
        let nCtx = Int(llama_n_ctx(ctx))
        let reserve = min(params.maxNewTokens, max(256, nCtx / 4))

        // Build prompt; drop oldest turns until it fits.
        var msgs = messages
        var tokens: [llama_token] = []
        while true {
            let prompt = applyTemplate(model: model, messages: msgs)
            tokens = try tokenize(vocab: vocab, text: prompt)
            if tokens.count + reserve <= nCtx { break }
            let firstNonSystem = msgs.firstIndex { $0.role != "system" }
            guard let idx = firstNonSystem, msgs.count - idx > 1 else {
                tokens = Array(tokens.suffix(max(1, nCtx - reserve)))
                break
            }
            msgs.remove(at: idx)
        }

        // Reuse KV cache for the shared prefix.
        let mem = llama_get_memory(ctx)
        var common = 0
        while common < cachedTokens.count, common < tokens.count, cachedTokens[common] == tokens[common] { common += 1 }
        common = min(common, tokens.count - 1)
        if common == 0 {
            llama_memory_clear(mem, true)
        } else if !llama_memory_seq_rm(mem, 0, Int32(common), -1) {
            llama_memory_clear(mem, true)
            common = 0
        }
        cachedTokens = Array(tokens.prefix(common))

        // Prefill remaining prompt tokens in chunks.
        var pending = Array(tokens[common...])
        let chunk = 512
        while !pending.isEmpty {
            if isCancelled(id) { return }
            let n = min(chunk, pending.count)
            var slice = Array(pending.prefix(n))
            let rc = slice.withUnsafeMutableBufferPointer { buf in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, Int32(n)))
            }
            if rc != 0 { cachedTokens = []; llama_memory_clear(mem, true); throw EngineError.decodeFailed(rc) }
            cachedTokens.append(contentsOf: slice)
            pending.removeFirst(n)
        }

        // Sampler chain.
        let sparams = llama_sampler_chain_default_params()
        guard let sampler = llama_sampler_chain_init(sparams) else { throw EngineError.decodeFailed(-100) }
        defer { llama_sampler_free(sampler) }
        let nVocab = llama_vocab_n_tokens(vocab)
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(nVocab, 64, 1.1, 0.0, 0.0))
        if params.temperature <= 0.01 {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.95, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_min_p(0.05, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(params.temperature))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 0...UInt32.max)))
        }

        var utf8Buffer: [UInt8] = []
        var generated = 0
        let start = Date()

        while generated < params.maxNewTokens, cachedTokens.count < nCtx {
            if isCancelled(id) { break }
            let token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }

            utf8Buffer.append(contentsOf: piece(vocab: vocab, token: token))
            if let s = String(bytes: utf8Buffer, encoding: .utf8) {
                emit(.token(s))
                utf8Buffer.removeAll()
            } else if utf8Buffer.count > 8 {
                emit(.token(String(decoding: utf8Buffer, as: UTF8.self)))
                utf8Buffer.removeAll()
            }

            var t = token
            let rc = llama_decode(ctx, llama_batch_get_one(&t, 1))
            if rc != 0 { cachedTokens = []; llama_memory_clear(mem, true); throw EngineError.decodeFailed(rc) }
            cachedTokens.append(token)
            generated += 1
        }
        if !utf8Buffer.isEmpty { emit(.token(String(decoding: utf8Buffer, as: UTF8.self))) }

        let elapsed = Date().timeIntervalSince(start)
        emit(.finished(tokensPerSecond: elapsed > 0 ? Double(generated) / elapsed : 0))
    }

    // MARK: Helpers

    private func applyTemplate(model: OpaquePointer, messages: [PromptMessage]) -> String {
        let tmpl = llama_model_chat_template(model, nil)
        var cStrings: [(UnsafeMutablePointer<CChar>, UnsafeMutablePointer<CChar>)] = messages.map {
            (strdup($0.role)!, strdup($0.content)!)
        }
        defer { cStrings.forEach { free($0.0); free($0.1) } }
        var chat = cStrings.map { llama_chat_message(role: UnsafePointer($0.0), content: UnsafePointer($0.1)) }

        let totalChars = messages.reduce(0) { $0 + $1.content.utf8.count } * 2 + 1024
        var buf = [CChar](repeating: 0, count: totalChars)
        var n = llama_chat_apply_template(tmpl, &chat, chat.count, true, &buf, Int32(buf.count))
        if n > buf.count {
            buf = [CChar](repeating: 0, count: Int(n) + 1)
            n = llama_chat_apply_template(tmpl, &chat, chat.count, true, &buf, Int32(buf.count))
        }
        if n < 0 {
            // Unknown template: fall back to ChatML.
            var s = ""
            for m in messages { s += "<|im_start|>\(m.role)\n\(m.content)<|im_end|>\n" }
            return s + "<|im_start|>assistant\n"
        }
        let bytes = buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func tokenize(vocab: OpaquePointer, text: String) throws -> [llama_token] {
        let utf8Count = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(utf8Count) + 16)
        var n = llama_tokenize(vocab, text, utf8Count, &tokens, Int32(tokens.count), true, true)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, utf8Count, &tokens, Int32(tokens.count), true, true)
        }
        guard n >= 0 else { throw EngineError.tokenizeFailed }
        return Array(tokens.prefix(Int(n)))
    }

    private func piece(vocab: OpaquePointer, token: llama_token) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 32)
        var n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, false)
        if n < 0 {
            buf = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, false)
        }
        return buf.prefix(Int(max(0, n))).map { UInt8(bitPattern: $0) }
    }
}

enum MemoryInfo {
    /// Memory this process can still allocate before iOS terminates it.
    static var available: Int64 { Int64(os_proc_available_memory()) }

    /// Current physical footprint of this process.
    static var footprint: Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    /// Total memory iOS grants this app.
    static var limit: Int64 { available + footprint }

    static func fits(modelBytes: Int64) -> Bool {
        let l = limit
        return l <= 0 || modelBytes + 400_000_000 + 512 * 150_000 <= l
    }
}
