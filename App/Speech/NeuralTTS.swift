import Foundation
import AVFoundation
import SherpaOnnxC

/// Офлайн-синтез: Silero напрямую, Supertonic и Piper через sherpa-onnx. Все вызовы идут в одной очереди.
final class NeuralTTS: @unchecked Sendable {
    static let shared = NeuralTTS()

    private let queue = DispatchQueue(label: "tts.neural", qos: .userInitiated)
    private var handle: OpaquePointer?
    private var silero: Silero?
    private var loaded = ""

    /// nil, если модель не загрузилась или текст нельзя произнести.
    func synthesize(_ text: String, voice key: String, language: String = "ru", speed: Double, pause: Double,
                    stress: Bool = true, knowsYo: Bool = false, style: Silero.Style = .init()) async -> AVAudioPCMBuffer? {
        await withCheckedContinuation { (c: CheckedContinuation<AVAudioPCMBuffer?, Never>) in
            queue.async {
                let pro = VoiceCatalog.proNumber(key)
                let words = language == "ru" ? RussianText.expand(text, latin: pro != nil) : text
                let marked = stress && language == "ru" ? Stress.shared.apply(words, knowsYo: knowsYo) : words
                c.resume(returning: pro.map { self.speak(marked, key: key, speaker: $0, speed: speed, pause: pause, style: style) }
                    ?? self.run(marked, key: key, language: language, speed: speed, pause: pause))
            }
        }
    }

    /// Заранее читает словари ударений, чтобы первая фраза не задержалась.
    func warmUpStress() { queue.async { Stress.shared.load() } }

    /// Освобождает память модели (около 100 МБ).
    func unload() { queue.async { self.release() } }

    private func release() {
        if let handle { SherpaOnnxDestroyOfflineTts(handle) }
        handle = nil
        silero = nil
        loaded = ""
    }

    private func load(_ key: String) -> Bool {
        let live = VoiceCatalog.isLive(key)
        let name = live && !MyVoices.isMine(key) ? "supertonic" : key
        if loaded == name, handle != nil { return true }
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
        func file(_ n: String) -> UnsafePointer<CChar>? { c(model.appendingPathComponent(n).path) }
        if live {
            config.model.supertonic.duration_predictor = file("duration_predictor.int8.onnx")
            config.model.supertonic.text_encoder = file("text_encoder.int8.onnx")
            config.model.supertonic.vector_estimator = file("vector_estimator.int8.onnx")
            config.model.supertonic.vocoder = file("vocoder.int8.onnx")
            config.model.supertonic.tts_json = file("tts.json")
            config.model.supertonic.unicode_indexer = file("unicode_indexer.bin")
            if MyVoices.isMine(key) {
                guard let own = MyVoices.model(key) else { return false }
                config.model.supertonic.voice_style = c(own.path)
            } else {
                config.model.supertonic.voice_style = file("voice.bin")
            }
        } else {
            guard let onnx = VoicePack.model(key, in: model) else { return false }
            config.model.vits.model = c(onnx.path)
            config.model.vits.tokens = file("tokens.txt")
            config.model.vits.data_dir = c(root.appendingPathComponent("espeak-ng-data").path)
            config.model.vits.noise_scale = 0.667
            config.model.vits.noise_scale_w = 0.8
            config.model.vits.length_scale = 1
        }
        config.model.num_threads = 2
        config.model.provider = c("cpu")
        config.max_num_sentences = 1
        config.silence_scale = 0.2
        handle = SherpaOnnxCreateOfflineTts(&config)
        loaded = handle == nil ? "" : name
        return handle != nil
    }

    private func speak(_ text: String, key: String, speaker: Int, speed: Double, pause: Double, style: Silero.Style) -> AVAudioPCMBuffer? {
        if loaded != "silero" || silero == nil {
            release()
            guard let folder = VoiceCatalog.modelFolder(key), let s = Silero(folder: folder) else { return nil }
            silero = s
            loaded = "silero"
        }
        let own = min(max(speed, TimeStretch.safe.lowerBound), TimeStretch.safe.upperBound)
        guard let x = silero?.say(text, speaker: speaker, rate: own, style: style) else { return nil }
        // После многоточия диктор держит паузу дольше.
        let trimmed = text.trimmingCharacters(in: .whitespaces), waits = trimmed.hasSuffix("…") || trimmed.hasSuffix("..")
        return buffer(TimeStretch.apply(x, rate: speed / own, sampleRate: Silero.sampleRate), rate: Silero.sampleRate, silence: (pause + (waits ? 0.25 : 0)) / speed)
    }

    private func run(_ text: String, key: String, language: String, speed: Double, pause: Double) -> AVAudioPCMBuffer? {
        guard load(key), let handle else { return nil }
        let own = min(max(speed, TimeStretch.safe.lowerBound), TimeStretch.safe.upperBound)
        var options = SherpaOnnxGenerationConfig()
        options.speed = Float(own)
        options.silence_scale = 0.2
        options.sid = VoiceCatalog.liveNumber(key) ?? 0
        // На большой скорости синтез должен успевать за чтением, поэтому шагов меньше.
        options.num_steps = speed > 1.6 ? 5 : 8
        let extra = strdup("{\"lang\": \"\(language)\"}")
        defer { free(extra) }
        options.extra = UnsafePointer(extra)
        guard let audio = SherpaOnnxOfflineTtsGenerateWithConfig(handle, text, &options, nil, nil) else { return nil }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        let rate = Double(audio.pointee.sample_rate)
        guard audio.pointee.n > 0, let source = audio.pointee.samples else { return nil }
        let samples = TimeStretch.apply(Array(UnsafeBufferPointer(start: source, count: Int(audio.pointee.n))),
                                        rate: speed / own, sampleRate: rate)
        return buffer(samples, rate: rate, silence: pause / speed)
    }

    private func buffer(_ samples: [Float], rate: Double, silence seconds: Double) -> AVAudioPCMBuffer? {
        let n = samples.count, silence = Int(rate * seconds)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n + silence)),
              let out = buffer.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: n) }
        (out + n).update(repeating: 0, count: silence)
        buffer.frameLength = AVAudioFrameCount(n + silence)
        return buffer
    }
}
