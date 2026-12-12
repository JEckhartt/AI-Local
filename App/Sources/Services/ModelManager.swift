import Foundation
import UIKit

struct DownloadState: Equatable {
    var received: Int64
    var total: Int64
    var fraction: Double { total > 0 ? Double(received) / Double(total) : 0 }
}

/// Keeps track of .gguf files in Documents/Models and downloads new ones.
///
/// Downloads stream straight into `<name>.gguf.part` inside the app container (no system
/// background-download daemon, which can't write into TrollStore app containers) and
/// resume with an HTTP Range request when interrupted.
@MainActor
final class ModelManager: NSObject, ObservableObject {
    static let shared = ModelManager()

    @Published private(set) var installed: [LocalModel] = []
    @Published private(set) var downloads: [String: DownloadState] = [:]   // key: catalog id
    @Published var lastError: String?
    @Published private(set) var isImporting = false

    let modelsDir: URL
    private var session: URLSession!
    private var tasks: [String: URLSessionDataTask] = [:]
    private var backgroundTasks: [String: UIBackgroundTaskIdentifier] = [:]

    /// Owned by the delegate queue only.
    nonisolated private let sinks = SinkTable()

    private override init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        modelsDir = docs.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6
        config.waitsForConnectivity = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "ailocal.downloads"
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        refresh()
    }

    func refresh() {
        let fm = FileManager.default
        // Pick up .gguf files dropped in the Documents root via the Files app.
        let docs = modelsDir.deletingLastPathComponent()
        for f in (try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension.lowercased() == "gguf" {
            try? fm.moveItem(at: f, to: modelsDir.appendingPathComponent(f.lastPathComponent))
        }
        let files = (try? fm.contentsOfDirectory(at: modelsDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        installed = files
            .filter { $0.pathExtension.lowercased() == "gguf" }
            .map { url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
                return LocalModel(fileName: url.lastPathComponent, url: url, sizeBytes: size)
            }
            .sorted { $0.displayName < $1.displayName }
    }

    func isInstalled(_ m: CatalogModel) -> Bool { installed.contains { $0.fileName == m.fileName } }

    var usedBytes: Int64 { installed.reduce(0) { $0 + $1.sizeBytes } }

    var freeBytes: Int64 {
        let values = try? modelsDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    private func partURL(_ m: CatalogModel) -> URL { modelsDir.appendingPathComponent(m.fileName + ".part") }

    /// Bytes already on disk from an earlier, interrupted download.
    func partialBytes(_ m: CatalogModel) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: partURL(m).path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Download

    func download(_ m: CatalogModel) {
        guard tasks[m.id] == nil, !isInstalled(m) else { return }
        lastError = nil

        let part = partURL(m)
        if !FileManager.default.fileExists(atPath: part.path) {
            FileManager.default.createFile(atPath: part.path, contents: nil)
        }
        let existing = partialBytes(m)
        if freeBytes > 0, freeBytes < m.sizeBytes - existing + 200_000_000 {
            lastError = "Niet genoeg opslag: nodig \(Format.bytes(m.sizeBytes - existing)), vrij \(Format.bytes(freeBytes))."
            return
        }

        var request = URLRequest(url: m.url)
        if existing > 0 { request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        task.taskDescription = m.id
        tasks[m.id] = task
        downloads[m.id] = DownloadState(received: existing, total: m.sizeBytes)

        // Ask iOS for extra time if the user briefly leaves the app.
        let bg = UIApplication.shared.beginBackgroundTask(withName: "download-\(m.id)") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask(m.id) }
        }
        backgroundTasks[m.id] = bg

        task.resume()
    }

    func cancel(_ m: CatalogModel) {
        tasks[m.id]?.cancel()
        tasks[m.id] = nil
        downloads[m.id] = nil
        endBackgroundTask(m.id)
        // Explicit cancel throws the partial file away.
        let part = partURL(m)
        session.delegateQueue.addOperation {
            try? FileManager.default.removeItem(at: part)
        }
    }

    private func endBackgroundTask(_ id: String) {
        if let bg = backgroundTasks.removeValue(forKey: id), bg != .invalid {
            UIApplication.shared.endBackgroundTask(bg)
        }
    }

    // MARK: Import / delete

    func importFile(at url: URL) async {
        isImporting = true
        defer { isImporting = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dest = modelsDir.appendingPathComponent(url.lastPathComponent)
        do {
            try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.copyItem(at: url, to: dest)
                var d = dest
                var rv = URLResourceValues(); rv.isExcludedFromBackup = true
                try? d.setResourceValues(rv)
            }.value
        } catch {
            lastError = "Importeren mislukt: \(error.localizedDescription)"
        }
        refresh()
    }

    func delete(_ m: LocalModel) {
        try? FileManager.default.removeItem(at: m.url)
        refresh()
    }

    // MARK: Delegate callbacks (main actor)

    fileprivate func progress(id: String, received: Int64, total: Int64) {
        guard tasks[id] != nil else { return }
        downloads[id] = DownloadState(received: received, total: total)
    }

    fileprivate func finished(id: String) {
        tasks[id] = nil
        downloads[id] = nil
        endBackgroundTask(id)
        refresh()
    }

    fileprivate func failed(id: String, message: String) {
        let wasActive = tasks[id] != nil
        tasks[id] = nil
        downloads[id] = nil
        endBackgroundTask(id)
        if wasActive {
            lastError = "Download onderbroken: \(message). Tik op Download om verder te gaan."
        }
    }
}

// MARK: - Streaming to disk

private final class DownloadSink {
    let id: String
    let fileName: String
    let partURL: URL
    let handle: FileHandle
    var received: Int64
    var total: Int64
    var lastReport = Date.distantPast
    var error: String?

    init(id: String, fileName: String, partURL: URL, handle: FileHandle, received: Int64, total: Int64) {
        self.id = id
        self.fileName = fileName
        self.partURL = partURL
        self.handle = handle
        self.received = received
        self.total = total
    }
}

/// Only touched from the session's serial delegate queue.
private final class SinkTable: @unchecked Sendable {
    var byTask: [Int: DownloadSink] = [:]
}

extension ModelManager: URLSessionDataDelegate {
    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let id = dataTask.taskDescription,
              let model = CatalogModel.all.first(where: { $0.id == id }),
              let http = response as? HTTPURLResponse else {
            completionHandler(.cancel); return
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Models", isDirectory: true)
        let part = dir.appendingPathComponent(model.fileName + ".part")
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: part.path) { fm.createFile(atPath: part.path, contents: nil) }

        var offset: Int64 = 0
        var total = model.sizeBytes
        switch http.statusCode {
        case 206:
            offset = ((try? fm.attributesOfItem(atPath: part.path))?[.size] as? NSNumber)?.int64Value ?? 0
            if let range = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = range.lastIndex(of: "/"),
               let t = Int64(range[range.index(after: slash)...]) {
                total = t
            }
        case 200:
            // Server ignored the range: start over.
            fm.createFile(atPath: part.path, contents: nil)
            if http.expectedContentLength > 0 { total = http.expectedContentLength }
        case 416:
            // Range not satisfiable: the part file is already complete.
            sinkFinished(id: id, fileName: model.fileName, part: part)
            completionHandler(.cancel); return
        default:
            let msg = "server gaf status \(http.statusCode)"
            Task { @MainActor in self.failed(id: id, message: msg) }
            completionHandler(.cancel); return
        }

        guard let handle = try? FileHandle(forWritingTo: part) else {
            Task { @MainActor in self.failed(id: id, message: "kan niet schrijven naar opslag") }
            completionHandler(.cancel); return
        }
        _ = try? handle.seekToEnd()
        sinks.byTask[dataTask.taskIdentifier] = DownloadSink(id: id, fileName: model.fileName, partURL: part,
                                                             handle: handle, received: offset, total: total)
        completionHandler(.allow)
    }

    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let sink = sinks.byTask[dataTask.taskIdentifier] else { return }
        do {
            try sink.handle.write(contentsOf: data)
        } catch {
            sink.error = "opslag vol of niet beschikbaar"
            dataTask.cancel()
            return
        }
        sink.received += Int64(data.count)
        let now = Date()
        if now.timeIntervalSince(sink.lastReport) > 0.25 {
            sink.lastReport = now
            let id = sink.id, r = sink.received, t = sink.total
            Task { @MainActor in self.progress(id: id, received: r, total: t) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let sink = sinks.byTask.removeValue(forKey: task.taskIdentifier) else { return }
        try? sink.handle.synchronize()
        try? sink.handle.close()
        let id = sink.id

        if let msg = sink.error {
            Task { @MainActor in self.failed(id: id, message: msg) }
            return
        }
        if let error {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            let msg = error.localizedDescription
            Task { @MainActor in self.failed(id: id, message: msg) }
            return
        }
        if sink.total > 0 && sink.received < sink.total {
            Task { @MainActor in self.failed(id: id, message: "verbinding verbroken") }
            return
        }
        sinkFinished(id: id, fileName: sink.fileName, part: sink.partURL)
    }

    nonisolated private func sinkFinished(id: String, fileName: String, part: URL) {
        var dest = part.deletingLastPathComponent().appendingPathComponent(fileName)
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: part, to: dest)
            var rv = URLResourceValues(); rv.isExcludedFromBackup = true
            try? dest.setResourceValues(rv)
            Task { @MainActor in self.finished(id: id) }
        } catch {
            let msg = error.localizedDescription
            Task { @MainActor in self.failed(id: id, message: msg) }
        }
    }
}
