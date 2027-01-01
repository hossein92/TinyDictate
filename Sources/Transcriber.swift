import Foundation

/// Offline speech recognition on top of tinyasr. All calls block; use from a background queue.
final class Transcriber {
    enum LanguageMode: String, CaseIterable {
        case auto, fa, en
        var title: String {
            switch self {
            case .auto: return "خودکار (فارسی / English)"
            case .fa: return "فارسی"
            case .en: return "English"
            }
        }
    }

    /// Language code -> model file name inside Resources/models.
    private let modelFiles: [String: String] = ["fa": "fa.tzf", "en": "en-ru-uk.tzf"]
    private let modelsDir: URL
    private var loaded: [String: OpaquePointer] = [:]   // file name -> tinyasr_models*
    private var lid: OpaquePointer?
    private let lock = NSLock()
    private let threads: UInt32

    /// Language used last time, fallback when auto-detect is unsure.
    var lastLanguage: String {
        get { UserDefaults.standard.string(forKey: "lastLanguage") ?? "fa" }
        set { UserDefaults.standard.set(newValue, forKey: "lastLanguage") }
    }

    init(modelsDir: URL) {
        self.modelsDir = modelsDir
        var p: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &p, &size, nil, 0) != 0 || p <= 0 { p = 4 }
        threads = UInt32(min(p, 6))
    }

    deinit {
        for (_, m) in loaded { tinyasr_free(m) }
        if let lid { tinylid_free(lid) }
    }

    private var vadPath: String { modelsDir.appendingPathComponent("silero_vad.onnx").path }

    /// Loads (once) and returns the model that recognizes `lang`.
    private func model(for lang: String) throws -> OpaquePointer {
        guard let file = modelFiles[lang] else { throw err("زبان پشتیبانی نمی‌شود: \(lang)") }
        if let m = loaded[file] { return m }
        var buf = [CChar](repeating: 0, count: 512)
        let path = modelsDir.appendingPathComponent(file).path
        guard let m = tinyasr_load_file(path, vadPath, &buf, buf.count) else {
            throw err("بارگذاری مدل ناموفق: \(String(cString: buf))")
        }
        tinyasr_set_threads(m, threads)
        loaded[file] = m
        return m
    }

    private func lidModel() -> OpaquePointer? {
        if let lid { return lid }
        guard let data = try? Data(contentsOf: modelsDir.appendingPathComponent("tinylid.bin")),
              let vad = try? Data(contentsOf: URL(fileURLWithPath: vadPath)) else { return nil }
        let m: OpaquePointer? = data.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, data.count) }
        guard let m else { return nil }
        _ = vad.withUnsafeBytes { tinylid_set_vad(m, $0.bindMemory(to: UInt8.self).baseAddress, vad.count) }
        tinylid_set_threads(m, threads)
        lid = m
        return m
    }

    /// Warm up the models so the first dictation is instant.
    func preload(mode: LanguageMode) {
        lock.lock(); defer { lock.unlock() }
        switch mode {
        case .auto:
            _ = lidModel()
            _ = try? model(for: lastLanguage)
        case .fa, .en:
            _ = try? model(for: mode.rawValue)
        }
    }

    private func detect(_ pcm: [Float]) -> String {
        guard let lid = lidModel() else { return lastLanguage }
        var out = [CChar](repeating: 0, count: 32)
        var p: Float = 0
        // Candidates: the user's fallback first.
        let cands = lastLanguage == "en" ? "en,fa" : "fa,en"
        let r = pcm.withUnsafeBufferPointer { tinylid_detect(lid, $0.baseAddress, $0.count, cands, &out, out.count, &p) }
        guard r == 1 else { return lastLanguage }
        let code = String(cString: out)
        let seconds = Double(pcm.count) / 16000
        let minP: Float = seconds < 1.5 ? 0.85 : (seconds < 3 ? 0.75 : 0.6)
        if p >= minP, modelFiles[code] != nil {
            lastLanguage = code
            return code
        }
        return (p >= 0.4 && modelFiles[code] != nil) ? code : lastLanguage
    }

    /// Transcribes 16 kHz mono float audio. Returns plain text.
    func transcribe(_ pcm: [Float], mode: LanguageMode) throws -> String {
        lock.lock(); defer { lock.unlock() }
        guard pcm.count > 16000 / 4 else { return "" }
        let lang = mode == .auto ? detect(pcm) : mode.rawValue
        let m = try model(for: lang)
        var buf = [CChar](repeating: 0, count: 512)
        guard let f = tinyasr_file_new(m, lang, 0, &buf, buf.count) else {
            throw err("خطا: \(String(cString: buf))")
        }
        defer { tinyasr_file_free(f) }

        var words: [(text: String, join: Bool)] = []
        func drain() {
            while let json = tinyasr_file_next(f) {
                let data = Data(String(cString: json).utf8)
                guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { continue }
                for w in arr {
                    guard let t = w["text"] as? String else { continue }
                    words.append((t, (w["join"] as? Bool) ?? false))
                }
            }
        }
        let chunk = 16000 * 5
        pcm.withUnsafeBufferPointer { ptr in
            var i = 0
            while i < ptr.count {
                let n = min(chunk, ptr.count - i)
                tinyasr_file_push(f, ptr.baseAddress! + i, n)
                drain()
                i += n
            }
        }
        tinyasr_file_finish(f)
        drain()

        var text = ""
        for w in words {
            if !text.isEmpty && !w.join { text += " " }
            text += w.text
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func err(_ s: String) -> NSError {
        NSError(domain: "TinyDictate", code: 1, userInfo: [NSLocalizedDescriptionKey: s])
    }
}
