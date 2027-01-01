import Foundation

struct ModelPaths: Equatable {
    let asr: String
    let vad: String
    let par: String?
}

struct Word: Decodable {
    let text: String
    let join: Bool?
}

/// Joins tinyasr words: a space between words unless a word has "join": true.
func joinWords(_ words: [Word]) -> String {
    var s = ""
    for w in words {
        if !s.isEmpty && !(w.join ?? false) && !s.hasSuffix("\n") { s += " " }
        s += w.text
    }
    return s
}

enum ASRError: LocalizedError {
    case load(String)
    case session(String)
    var errorDescription: String? {
        switch self {
        case .load(let s): return "Could not load the model: \(s)"
        case .session(let s): return "Could not start recognition: \(s)"
        }
    }
}

/// Thin wrapper over the tinyasr / tinylid C API. Every call runs on one high-QoS serial queue.
final class ASREngine: @unchecked Sendable {
    static let shared = ASREngine()

    let queue = DispatchQueue(label: "tinyasr", qos: .userInitiated)
    private var loaded: [String: OpaquePointer] = [:]   // asr path -> tinyasr_models
    private var loadOrder: [String] = []
    private var parLoaded: [String: String] = [:]       // asr path -> tinypar path applied
    private var lid: OpaquePointer?
    private var lidKey = ""

    private var session: OpaquePointer?
    private var committed: [Word] = []
    private var partial: [Word] = []

    private let threads: UInt32 = {
        var n: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0) != 0 || n <= 0 { n = 4 }
        return UInt32(min(n, 8))
    }()

    // MARK: Models

    /// Frees a loaded model (after delete / update of its file).
    func invalidate(path: String) {
        queue.async {
            if self.loaded[path] != nil, let s = self.session { tinyasr_session_free(s); self.session = nil }
            if let m = self.loaded.removeValue(forKey: path) { tinyasr_free(m) }
            self.loadOrder.removeAll { $0 == path }
            self.parLoaded[path] = nil
            if self.lidKey.contains(path) { tinylid_free(self.lid); self.lid = nil; self.lidKey = "" }
        }
    }

    /// Must run on `queue`.
    private func models(_ p: ModelPaths) throws -> OpaquePointer {
        if let m = loaded[p.asr] {
            loadOrder.removeAll { $0 == p.asr }; loadOrder.append(p.asr)
            return m
        }
        var err = [CChar](repeating: 0, count: 512)
        guard let m = tinyasr_load_file(p.asr, p.vad, &err, err.count) else {
            let msg = String(cString: err)
            let bad = p.asr
            Task { @MainActor in ModelStore.shared.markCorrupt(path: bad) }
            throw ASRError.load(msg)
        }
        if let par = p.par {
            if tinyasr_set_para_file(m, par, &err, err.count) != 1 { NSLog("tinypar: %@", String(cString: err)) }
        }
        tinyasr_set_threads(m, threads)
        loaded[p.asr] = m
        loadOrder.append(p.asr)
        // Each model takes ~120 MiB: keep at most two in memory.
        while loadOrder.count > 2 {
            let old = loadOrder.removeFirst()
            if let om = loaded.removeValue(forKey: old) { tinyasr_free(om) }
        }
        return m
    }

    /// Loads the model ahead of time so the first dictation starts instantly.
    func preload(_ p: ModelPaths) {
        queue.async { _ = try? self.models(p) }
    }

    // MARK: Live preview

    func startLive(_ p: ModelPaths, lang: String) throws {
        try queue.sync {
            if let s = session { tinyasr_session_free(s); session = nil }
            committed = []; partial = []
            let m = try models(p)
            var err = [CChar](repeating: 0, count: 512)
            guard let s = tinyasr_session_new(m, lang, nil, 0, 0, &err, err.count) else {
                throw ASRError.session(String(cString: err))
            }
            session = s
        }
    }

    /// Pushes audio to the live session; calls back (on the engine queue) with the preview text.
    func pushLive(_ samples: [Float], onText: @escaping (String) -> Void) {
        queue.async {
            guard let s = self.session else { return }
            let json = samples.withUnsafeBufferPointer { tinyasr_session_push(s, $0.baseAddress, $0.count) }
            if self.handle(json) { onText(joinWords(self.committed + self.partial)) }
        }
    }

    func cancelLive() {
        queue.async {
            if let s = self.session { tinyasr_session_free(s); self.session = nil }
        }
    }

    private struct Event: Decodable {
        let type: String
        let words: [Word]?
        let open: [Word]?
        let tail: [Word]?
    }

    private func handle(_ json: UnsafePointer<CChar>?) -> Bool {
        guard let json, let data = String(cString: json).data(using: .utf8),
              let events = try? JSONDecoder().decode([Event].self, from: data), !events.isEmpty else { return false }
        var changed = false
        for e in events {
            switch e.type {
            case "commit": committed += e.words ?? []; partial = []; changed = true
            case "partial": partial = (e.open ?? []) + (e.tail ?? []); changed = true
            case "replace": committed = e.words ?? []; partial = []; changed = true
            default: break
            }
        }
        return changed
    }

    // MARK: Final pass

    /// Full-context (more accurate) pass over the whole recording.
    func transcribe(_ samples: [Float], _ p: ModelPaths, lang: String) throws -> String {
        try queue.sync {
            if let s = session { tinyasr_session_free(s); session = nil }
            let m = try models(p)
            var err = [CChar](repeating: 0, count: 512)
            guard let f = tinyasr_file_new(m, lang, 0, &err, err.count) else {
                throw ASRError.session(String(cString: err))
            }
            defer { tinyasr_file_free(f) }
            var words: [Word] = []
            func drain() {
                while let j = tinyasr_file_next(f) {
                    if let d = String(cString: j).data(using: .utf8),
                       let w = try? JSONDecoder().decode([Word].self, from: d) { words += w }
                }
            }
            let chunk = 16000 * 10
            samples.withUnsafeBufferPointer { buf in
                var i = 0
                while i < buf.count {
                    let n = min(chunk, buf.count - i)
                    tinyasr_file_push(f, buf.baseAddress! + i, n)
                    drain()
                    i += n
                }
            }
            tinyasr_file_finish(f)
            drain()
            var text = joinWords(words).trimmingCharacters(in: .whitespacesAndNewlines)
            // The end-of-turn head marks a "cut off" last sentence with "..."; for dictation, end it normally.
            if text.hasSuffix("...") && !text.hasSuffix("....") {
                text.removeLast(3)
                if let last = text.last, !".?!。？！".contains(last) { text += "." }
            }
            return text
        }
    }

    // MARK: Language detection

    /// Returns the detected code and its probability, or nil when there's no speech.
    func detect(_ samples: [Float], candidates: [String], lidPath: String, vadPath: String) -> (String, Float)? {
        queue.sync {
            let key = lidPath + "|" + vadPath
            if lid == nil || lidKey != key {
                if let l = lid { tinylid_free(l) }
                lid = nil
                guard let ld = try? Data(contentsOf: URL(fileURLWithPath: lidPath)),
                      let vd = try? Data(contentsOf: URL(fileURLWithPath: vadPath)) else { return nil }
                lid = ld.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, ld.count) }
                guard let l = lid else { return nil }
                _ = vd.withUnsafeBytes { tinylid_set_vad(l, $0.bindMemory(to: UInt8.self).baseAddress, vd.count) }
                tinylid_set_threads(l, threads)
                lidKey = key
            }
            guard let l = lid else { return nil }
            var out = [CChar](repeating: 0, count: 32)
            var p: Float = 0
            let r = samples.withUnsafeBufferPointer {
                tinylid_detect(l, $0.baseAddress, $0.count, candidates.joined(separator: ","), &out, out.count, &p)
            }
            return r == 1 ? (String(cString: out), p) : nil
        }
    }
}
