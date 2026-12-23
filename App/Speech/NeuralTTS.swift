import Foundation
import AVFoundation
import SherpaOnnxC

/// Офлайн-синтез моделями Piper через sherpa-onnx. Все вызовы идут в одной очереди.
final class NeuralTTS: @unchecked Sendable {
    static let shared = NeuralTTS()

    private let queue = DispatchQueue(label: "tts.neural", qos: .userInitiated)
    private var handle: OpaquePointer?
    private var loaded = ""

    /// nil, если модель не загрузилась или текст нельзя произнести.
    func synthesize(_ text: String, voice key: String, speed: Double, pause: Double) async -> AVAudioPCMBuffer? {
        await withCheckedContinuation { (c: CheckedContinuation<AVAudioPCMBuffer?, Never>) in
            queue.async { c.resume(returning: self.run(text, key: key, speed: speed, pause: pause)) }
        }
    }

    /// Освобождает память модели (около 100 МБ).
    func unload() { queue.async { self.release() } }

    private func release() {
        if let handle { SherpaOnnxDestroyOfflineTts(handle) }
        handle = nil
        loaded = ""
    }

    private func load(_ key: String) -> Bool {
        if loaded == key, handle != nil { return true }
        release()
        guard let model = VoiceCatalog.modelFolder(key), let root = VoiceCatalog.folder else { return false }
        var allocated: [UnsafeMutablePointer<CChar>] = []
        func c(_ s: String) -> UnsafePointer<CChar>? {
            guard let p = strdup(s) else { return nil }
            allocated.append(p)
            return UnsafePointer(p)
        }
        defer { allocated.forEach { free($0) } }

        var config = SherpaOnnxOfflineTtsConfig()
        config.model.vits.model = c(model.appendingPathComponent("model.onnx").path)
        config.model.vits.tokens = c(model.appendingPathComponent("tokens.txt").path)
        config.model.vits.data_dir = c(root.appendingPathComponent("espeak-ng-data").path)
        config.model.vits.noise_scale = 0.667
        config.model.vits.noise_scale_w = 0.8
        config.model.vits.length_scale = 1
        config.model.num_threads = 2
        config.model.provider = c("cpu")
        config.max_num_sentences = 1
        config.silence_scale = 0.2
        handle = SherpaOnnxCreateOfflineTts(&config)
        loaded = handle == nil ? "" : key
        return handle != nil
    }

    private func run(_ text: String, key: String, speed: Double, pause: Double) -> AVAudioPCMBuffer? {
        guard load(key), let handle,
              let audio = SherpaOnnxOfflineTtsGenerate(handle, text, 0, Float(speed)) else { return nil }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        let n = Int(audio.pointee.n), rate = Double(audio.pointee.sample_rate)
        guard n > 0, let samples = audio.pointee.samples else { return nil }
        let silence = Int(rate * pause / speed)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n + silence)),
              let out = buffer.floatChannelData?[0] else { return nil }
        out.update(from: samples, count: n)
        (out + n).update(repeating: 0, count: silence)
        buffer.frameLength = AVAudioFrameCount(n + silence)
        return buffer
    }
}
