import Foundation
import UIKit

struct DownloadState: Equatable {
    var received: Int64
    var total: Int64
    var fraction: Double { total > 0 ? Double(received) / Double(total) : 0 }
}

/// Keeps track of .gguf files in Documents/Models and downloads new ones in the background.
@MainActor
final class ModelManager: NSObject, ObservableObject {
    static let shared = ModelManager()
    static let sessionID = "nl.ailocal.app.downloads"

    @Published private(set) var installed: [LocalModel] = []
    @Published private(set) var downloads: [String: DownloadState] = [:]   // key: catalog id
    @Published var lastError: String?
    @Published private(set) var isImporting = false

    var backgroundCompletionHandler: (() -> Void)?

    let modelsDir: URL
    private var session: URLSession!
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var resumeData: [String: Data] = [:]

    private override init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        modelsDir = docs.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        refresh()
        session.getAllTasks { tasks in
            Task { @MainActor in
                for case let t as URLSessionDownloadTask in tasks {
                    guard let id = t.taskDescription else { continue }
                    self.tasks[id] = t
                    self.downloads[id] = DownloadState(received: t.countOfBytesReceived,
                                                       total: max(t.countOfBytesExpectedToReceive, CatalogModel.all.first { $0.id == id }?.sizeBytes ?? 0))
                }
            }
        }
    }

    func refresh() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: modelsDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        // Also pick up .gguf files dropped in the Documents root via the Files app.
        let docs = modelsDir.deletingLastPathComponent()
        for f in (try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension.lowercased() == "gguf" {
            try? fm.moveItem(at: f, to: modelsDir.appendingPathComponent(f.lastPathComponent))
        }
        let all = files + ((try? fm.contentsOfDirectory(at: modelsDir, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
        var seen = Set<String>()
        installed = all
            .filter { $0.pathExtension.lowercased() == "gguf" }
            .filter { seen.insert($0.lastPathComponent).inserted }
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

    // MARK: Download

    func download(_ m: CatalogModel) {
        guard tasks[m.id] == nil, !isInstalled(m) else { return }
        lastError = nil
        let task: URLSessionDownloadTask
        if let data = resumeData.removeValue(forKey: m.id) {
            task = session.downloadTask(withResumeData: data)
        } else {
            task = session.downloadTask(with: m.url)
        }
        task.taskDescription = m.id
        tasks[m.id] = task
        downloads[m.id] = DownloadState(received: 0, total: m.sizeBytes)
        task.resume()
    }

    func cancel(_ m: CatalogModel) {
        tasks[m.id]?.cancel()
        tasks[m.id] = nil
        downloads[m.id] = nil
        resumeData[m.id] = nil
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
        let fallback = CatalogModel.all.first { $0.id == id }?.sizeBytes ?? 0
        downloads[id] = DownloadState(received: received, total: total > 0 ? total : fallback)
    }

    fileprivate func finished(id: String) {
        tasks[id] = nil
        downloads[id] = nil
        refresh()
    }

    fileprivate func failed(id: String, error: Error) {
        tasks[id] = nil
        downloads[id] = nil
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled && ns.domain == NSURLErrorDomain { return }
        if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { resumeData[id] = data }
        lastError = "Download mislukt: \(error.localizedDescription). Tik opnieuw om verder te gaan."
    }
}

extension ModelManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        Task { @MainActor in self.progress(id: id, received: totalBytesWritten, total: totalBytesExpectedToWrite) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription,
              let model = CatalogModel.all.first(where: { $0.id == id }) else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let err = NSError(domain: "AILocal", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "server gaf status \(http.statusCode)"])
            Task { @MainActor in self.failed(id: id, error: err) }
            return
        }
        // Must move synchronously before returning.
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Models", isDirectory: true)
        var dest = dir.appendingPathComponent(model.fileName)
        do {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.moveItem(at: location, to: dest)
            var rv = URLResourceValues(); rv.isExcludedFromBackup = true
            try? dest.setResourceValues(rv)
            Task { @MainActor in self.finished(id: id) }
        } catch {
            Task { @MainActor in self.failed(id: id, error: error) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return }
        Task { @MainActor in self.failed(id: id, error: error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            self.backgroundCompletionHandler?()
            self.backgroundCompletionHandler = nil
        }
    }
}
