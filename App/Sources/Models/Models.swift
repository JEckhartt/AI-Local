import Foundation

// MARK: Chat

enum Role: String, Codable {
    case user, assistant
}

struct Message: Identifiable, Codable, Equatable {
    var id = UUID()
    var role: Role
    var content: String
    var createdAt = Date()
    var tokensPerSecond: Double?
}

struct Conversation: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String = "Nieuw gesprek"
    var messages: [Message] = []
    var createdAt = Date()
    var updatedAt = Date()

    var preview: String {
        let text = messages.last.map { ThinkFilter.visible($0.content) } ?? ""
        return text.replacingOccurrences(of: "\n", with: " ")
    }
}

// MARK: Model catalog

struct CatalogModel: Identifiable, Hashable {
    let id: String
    let name: String
    let fileName: String
    let url: URL
    let sizeBytes: Int64
    let note: String
    /// Appended to the system prompt (e.g. to turn off "thinking" for hybrid models).
    let systemSuffix: String?

    static let all: [CatalogModel] = [
        CatalogModel(
            id: "qwen3-4b",
            name: "Qwen3 4B",
            fileName: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
            url: URL(string: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf")!,
            sizeBytes: 2_497_281_120,
            note: "beste antwoorden",
            systemSuffix: nil),
        CatalogModel(
            id: "qwen3-1.7b",
            name: "Qwen3 1.7B",
            fileName: "Qwen3-1.7B-Q4_K_M.gguf",
            url: URL(string: "https://huggingface.co/unsloth/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf")!,
            sizeBytes: 1_107_409_472,
            note: "sneller, minder slim",
            systemSuffix: "/no_think"),
        CatalogModel(
            id: "gemma3-4b",
            name: "Gemma 3 4B",
            fileName: "gemma-3-4b-it-Q4_K_M.gguf",
            url: URL(string: "https://huggingface.co/unsloth/gemma-3-4b-it-GGUF/resolve/main/gemma-3-4b-it-Q4_K_M.gguf")!,
            sizeBytes: 2_489_894_016,
            note: "goed in talen",
            systemSuffix: nil),
        CatalogModel(
            id: "llama3.2-3b",
            name: "Llama 3.2 3B",
            fileName: "Llama-3.2-3B-Instruct-Q4_K_M.gguf",
            url: URL(string: "https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF/resolve/main/Llama-3.2-3B-Instruct-Q4_K_M.gguf")!,
            sizeBytes: 2_019_377_696,
            note: "algemeen",
            systemSuffix: nil),
        CatalogModel(
            id: "phi4-mini",
            name: "Phi-4 mini",
            fileName: "Phi-4-mini-instruct-Q4_K_M.gguf",
            url: URL(string: "https://huggingface.co/unsloth/Phi-4-mini-instruct-GGUF/resolve/main/Phi-4-mini-instruct-Q4_K_M.gguf")!,
            sizeBytes: 2_491_874_272,
            note: "sterk in redeneren",
            systemSuffix: nil),
    ]

    static func byFileName(_ name: String) -> CatalogModel? { all.first { $0.fileName == name } }
}

/// A .gguf file present on the device.
struct LocalModel: Identifiable, Hashable {
    var id: String { fileName }
    let fileName: String
    let url: URL
    let sizeBytes: Int64

    var catalog: CatalogModel? { CatalogModel.byFileName(fileName) }
    var displayName: String {
        catalog?.name ?? (fileName as NSString).deletingPathExtension
    }
    var quant: String {
        let upper = fileName.uppercased()
        for q in ["Q4_K_M", "Q4_K_S", "Q5_K_M", "Q6_K", "Q8_0", "Q4_0", "IQ4_XS", "Q3_K_M", "F16"] where upper.contains(q) { return q }
        return "GGUF"
    }
}

// MARK: Formatting

enum Format {
    static func bytes(_ b: Int64) -> String {
        let gb = Double(b) / 1_000_000_000
        if gb >= 1 { return String(format: "%.1f GB", gb).replacingOccurrences(of: ".", with: ",") }
        return String(format: "%.0f MB", Double(b) / 1_000_000)
    }
}

// MARK: Thinking-tag filter

enum ThinkFilter {
    /// Removes <think>…</think> blocks. Returns nil-ish empty when still thinking.
    static func visible(_ raw: String) -> String {
        var s = raw
        while let open = s.range(of: "<think>") {
            if let close = s.range(of: "</think>", range: open.upperBound..<s.endIndex) {
                s.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                s.removeSubrange(open.lowerBound..<s.endIndex)
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isThinking(_ raw: String) -> Bool {
        guard let open = raw.range(of: "<think>", options: .backwards) else { return false }
        return raw.range(of: "</think>", range: open.upperBound..<raw.endIndex) == nil
    }
}
