import AVFoundation
import Foundation

func loadAudio(_ path: String) -> [Float] {
    let f = try! AVAudioFile(forReading: URL(fileURLWithPath: path))
    let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    let inBuf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try! f.read(into: inBuf)
    let conv = AVAudioConverter(from: f.processingFormat, to: target)!
    let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(f.length) * 16000 / f.processingFormat.sampleRate) + 1024)!
    var fed = false
    _ = conv.convert(to: out, error: nil) { _, s in
        if fed { s.pointee = .endOfStream; return nil }
        fed = true; s.pointee = .haveData; return inBuf
    }
    return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
}

let args = CommandLine.arguments
let lang = args[1], audio = args[2]
let sem = DispatchSemaphore(value: 0)
Task { @MainActor in
    let store = ModelStore.shared
    print("lib version", store.libVersion)
    await store.refreshCatalog()
    print("entries", store.entries.count, "rows", store.languageRows.count, "first rows", store.languageRows.prefix(4).map(\.base))
    guard let e = store.entry(for: lang) else { print("no entry"); exit(1) }
    if !store.isInstalled(e) { await store.download(e) }
    print("error:", store.lastError ?? "none", "installed:", store.installed.keys.sorted())
    let p = ModelPaths(asr: store.localPath(for: e)!, vad: store.helperPath(.vad)!, par: store.helperPath(.par))
    let samples = loadAudio(audio)
    print("samples", samples.count)
    let lid = store.helperPath(.lid)!
    Task.detached {
        let t0 = Date()
        if let d = ASREngine.shared.detect(samples, candidates: ["en", "fa", "ru"], lidPath: lid, vadPath: p.vad) { print("detected", d) }
        try! ASREngine.shared.startLive(p, lang: lang)
        ASREngine.shared.pushLive(samples) { print("live:", $0) }
        let text = try! ASREngine.shared.transcribe(samples, p, lang: lang)
        print("final:", text, String(format: "(%.2fs)", Date().timeIntervalSince(t0)))
        sem.signal()
    }
}
while sem.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.main.run(until: Date() + 0.05) }
