import AVFoundation

/// Records the default microphone as mono 16 kHz float, the format tinyasr wants.
final class AudioRecorder {
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var buffer: [Float] = []
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    /// Called on the audio thread with each converted chunk.
    var onChunk: (([Float]) -> Void)?
    /// Called with the input level (0...1), for the HUD meter.
    var onLevel: ((Float) -> Void)?

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    func start() throws {
        lock.lock(); buffer.removeAll(keepingCapacity: true); lock.unlock()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, let conv = AVAudioConverter(from: format, to: target) else {
            throw NSError(domain: "TinyDictate", code: 2, userInfo: [NSLocalizedDescriptionKey: "No microphone available"])
        }
        converter = conv
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buf, _ in
            self?.convert(buf)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    /// Stops and returns everything recorded.
    func stop() -> [Float] {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        converter = nil
        lock.lock(); defer { lock.unlock() }
        return buffer
    }

    private func convert(_ input: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = target.sampleRate / input.format.sampleRate
        let cap = AVAudioFrameCount(Double(input.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        guard err == nil, let ch = out.floatChannelData, out.frameLength > 0 else { return }
        let samples = Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
        lock.lock(); buffer += samples; lock.unlock()
        onChunk?(samples)
        if let onLevel {
            var sum: Float = 0
            for s in samples { sum += s * s }
            onLevel(min(1, sqrt(sum / Float(samples.count)) * 6))
        }
    }
}
