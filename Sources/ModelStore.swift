import Foundation

/// One entry of models.json.
struct ModelEntry: Codable, Hashable {
    let languages: [String]
    let model: String
    let version: Int

    /// Local (unpacked) file name, e.g. "en-ru-uk.tzf".
    var fileName: String {
        let last = URL(string: model)?.lastPathComponent ?? model
        return last.hasSuffix(".gz") ? String(last.dropLast(3)) : last
    }
}

/// What we remember about a downloaded file.
struct InstalledFile: Codable {
    let url: String
    let version: Int
}

/// A row in the language list: one base language with its variants.
struct LanguageRow: Identifiable, Hashable {
    let base: String
    let codes: [String]
    var id: String { base }
}

enum HelperModel: String, CaseIterable {
    case vad = "silero-vad"
    case lid = "tinylid"
    case par = "tinypar"
}

func normCode(_ c: String) -> String {
    c.lowercased().replacingOccurrences(of: "_", with: "-")
}

func baseCode(_ c: String) -> String {
    String(normCode(c).split(separator: "-").first ?? Substring(c))
}

/// Downloads, resolves (per the INTEGRATION.md version rule) and tracks the model files on disk.
@MainActor
final class ModelStore: ObservableObject {
    static let shared = ModelStore()
    static let catalogURL = URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models.json")!

    @Published private(set) var entries: [ModelEntry] = []
    @Published private(set) var installed: [String: InstalledFile] = [:]   // fileName -> meta
    @Published private(set) var progress: [String: Double] = [:]          // fileName -> 0...1 while downloading
    @Published var lastError: String?
    @Published private(set) var isRefreshing = false

    let libVersion = Int(tinyasr_version())

    let rootDir: URL
    let modelsDir: URL
    private var catalogFile: URL { rootDir.appendingPathComponent("models.json") }
    private var installedFile: URL { rootDir.appendingPathComponent("installed.json") }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootDir = support.appendingPathComponent("TinyDictate", isDirectory: true)
        modelsDir = rootDir.appendingPathComponent("models", isDirectory: true)
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)

        if let d = try? Data(contentsOf: catalogFile), let e = try? JSONDecoder().decode([ModelEntry].self, from: d) {
            entries = e
        }
        if let d = try? Data(contentsOf: installedFile),
           let i = try? JSONDecoder().decode([String: InstalledFile].self, from: d) {
            // Drop anything missing on disk or newer than this library (app downgrade).
            installed = i.filter { name, meta in
                meta.version <= libVersion && FileManager.default.fileExists(atPath: modelsDir.appendingPathComponent(name).path)
            }
        }
    }

    // MARK: Resolve

    /// code (normalized) -> entry, following the version rule.
    var resolved: [String: ModelEntry] {
        var best: [String: ModelEntry] = [:]
        for e in entries where e.version <= libVersion {
            for code in e.languages {
                let k = normCode(code)
                if let b = best[k], b.version >= e.version { continue }
                best[k] = e
            }
        }
        return best
    }

    /// Speech languages, one row per base, user's system languages first, then file order.
    var languageRows: [LanguageRow] {
        let best = resolved
        let helpers = Set(HelperModel.allCases.map(\.rawValue))
        var order: [String] = []
        var codes: [String: [String]] = [:]
        for e in entries where e.version <= libVersion {
            for code in e.languages where !helpers.contains(code) {
                guard best[normCode(code)] == e else { continue }
                let b = baseCode(code)
                if codes[b] == nil { order.append(b) }
                if !(codes[b]?.contains(code) ?? false) { codes[b, default: []].append(code) }
            }
        }
        let preferred = Locale.preferredLanguages.map { baseCode($0) }
        let sorted = order.enumerated().sorted { a, b in
            let pa = preferred.firstIndex(of: a.element) ?? Int.max
            let pb = preferred.firstIndex(of: b.element) ?? Int.max
            return pa != pb ? pa < pb : a.offset < b.offset
        }.map(\.element)
        return sorted.map { LanguageRow(base: $0, codes: codes[$0] ?? []) }
    }

    func entry(for code: String) -> ModelEntry? { resolved[normCode(code)] }
    func helperEntry(_ h: HelperModel) -> ModelEntry? { resolved[h.rawValue] }

    func isInstalled(_ e: ModelEntry) -> Bool {
        installed[e.fileName]?.url == e.model
    }

    /// Installed even if an update exists (different URL) — usable until the new one is ready.
    func localPath(for e: ModelEntry) -> String? {
        guard installed[e.fileName] != nil else { return nil }
        return modelsDir.appendingPathComponent(e.fileName).path
    }

    func helperPath(_ h: HelperModel) -> String? {
        guard let e = helperEntry(h) else { return nil }
        return localPath(for: e)
    }

    /// All language codes whose model file is on disk.
    var installedCodes: [String] {
        languageRows.flatMap(\.codes).filter { c in entry(for: c).map { localPath(for: $0) != nil } ?? false }
    }

    // MARK: Catalog

    func refreshCatalogIfNeeded() async {
        let age = (try? catalogFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { Date().timeIntervalSince($0) } ?? .infinity
        if entries.isEmpty || age > 24 * 3600 { await refreshCatalog() }
    }

    func refreshCatalog() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let (data, resp) = try await URLSession.shared.data(from: Self.catalogURL)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let e = try JSONDecoder().decode([ModelEntry].self, from: data)
            entries = e
            try data.write(to: catalogFile, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Could not fetch the model list: \(error.localizedDescription)"
        }
    }

    // MARK: Download

    /// Downloads a speech model plus the helpers it needs (VAD, language id, paragraphs).
    func download(_ e: ModelEntry) async {
        for h in HelperModel.allCases {
            if let he = helperEntry(h), !isInstalled(he) { await downloadFile(he) }
        }
        await downloadFile(e)
    }

    func downloadFile(_ e: ModelEntry) async {
        let name = e.fileName
        guard progress[name] == nil, let url = URL(string: e.model) else { return }
        progress[name] = 0
        defer { progress[name] = nil }
        do {
            let gz = try await Downloader.download(url) { p in
                Task { @MainActor in if self.progress[name] != nil { self.progress[name] = p } }
            }
            defer { try? FileManager.default.removeItem(at: gz) }
            let tmp = modelsDir.appendingPathComponent(name + ".part")
            try gunzip(gz, to: tmp)
            let dst = modelsDir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: dst.path) {
                _ = try FileManager.default.replaceItemAt(dst, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: dst)
            }
            installed[name] = InstalledFile(url: e.model, version: e.version)
            saveInstalled()
            ASREngine.shared.invalidate(path: dst.path)
            lastError = nil
        } catch {
            lastError = "Download of \(name) failed: \(error.localizedDescription)"
        }
    }

    func delete(_ e: ModelEntry) {
        let p = modelsDir.appendingPathComponent(e.fileName)
        ASREngine.shared.invalidate(path: p.path)
        try? FileManager.default.removeItem(at: p)
        installed[e.fileName] = nil
        saveInstalled()
    }

    /// Called after a failed tinyasr_load: the file is bad, fetch it again next time.
    func markCorrupt(path: String) {
        let name = URL(fileURLWithPath: path).lastPathComponent
        try? FileManager.default.removeItem(atPath: path)
        installed[name] = nil
        saveInstalled()
    }

    private func saveInstalled() {
        if let d = try? JSONEncoder().encode(installed) { try? d.write(to: installedFile, options: .atomic) }
    }

    private func gunzip(_ src: URL, to dst: URL) throws {
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let out = try FileHandle(forWritingTo: dst)
        defer { try? out.close() }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        p.arguments = ["-c", src.path]
        p.standardOutput = out
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            try? FileManager.default.removeItem(at: dst)
            throw NSError(domain: "TinyDictate", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not unpack the file"])
        }
    }
}

/// URLSession download with a progress callback.
final class Downloader: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Double) -> Void
    private var cont: CheckedContinuation<URL, Error>?

    private init(onProgress: @escaping (Double) -> Void) { self.onProgress = onProgress }

    static func download(_ url: URL, onProgress: @escaping (Double) -> Void) async throws -> URL {
        let d = Downloader(onProgress: onProgress)
        let session = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { c in
            d.cont = c
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let code = (downloadTask.response as? HTTPURLResponse)?.statusCode, code != 200 {
            cont?.resume(throwing: URLError(.badServerResponse)); cont = nil; return
        }
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gz")
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            cont?.resume(returning: keep)
        } catch {
            cont?.resume(throwing: error)
        }
        cont = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { cont?.resume(throwing: error); cont = nil }
    }
}
