import Foundation
import AVFoundation

/// Сохраняет главу в M4A, чтобы слушать её в любом плеере.
@MainActor
final class AudioExporter: ObservableObject {
    @Published private(set) var progress: Double?
    @Published var result: URL?
    @Published var error: String?

    private var task: Task<Void, Never>?
    private var file: AVAudioFile?
    private let synth = AVSpeechSynthesizer()

    func cancel() {
        task?.cancel()
        progress = nil
    }

    func export(chapter: Chapter, book: String, language: String, settings: AppSettings) {
        guard progress == nil else { return }
        result = nil
        error = nil
        progress = 0
        let voice = settings.voice(for: language)
        let prefs = settings.prefs
        let knowsYo = chapter.paragraphs.contains(where: Stress.containsYo)
        let name = "\(book) - \(chapter.title)".components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|\n")).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(String(name.prefix(80)) + ".m4a")
        try? FileManager.default.removeItem(at: url)

        task = Task {
            let list = SentenceSplitter.split(chapter.paragraphs)
            do {
                for (i, s) in list.enumerated() {
                    try Task.checkCancellation()
                    let text = SpokenText.prepare(s.text, language: language, rules: prefs.rules)
                    if SpokenText.isSpeakable(text) {
                        if voice.hasPrefix("neural:") {
                            if let b = await NeuralTTS.shared.synthesize(text, voice: String(voice.dropFirst(7)), language: language,
                                                                         speed: prefs.speed, pause: s.endsParagraph ? 0.45 : 0.2,
                                                                         stress: prefs.stress, knowsYo: knowsYo, style: prefs.style) {
                                try write(b, to: url)
                            }
                        } else {
                            let u = AVSpeechUtterance(string: text)
                            u.voice = AVSpeechSynthesisVoice(identifier: voice)
                            u.rate = SpokenText.systemRate(prefs.speed)
                            u.pitchMultiplier = Float(prefs.pitch)
                            for b in await render(u) { try write(b, to: url) }
                        }
                    }
                    if !Task.isCancelled { progress = Double(i + 1) / Double(max(1, list.count)) }
                }
                let ok = file != nil
                file = nil // закрывает файл и дописывает заголовок
                if ok { result = url } else { error = "Не удалось создать аудио." }
            } catch is CancellationError {
                file = nil
                try? FileManager.default.removeItem(at: url)
            } catch {
                file = nil
                self.error = error.localizedDescription
            }
            progress = nil
        }
    }

    private func write(_ b: AVAudioPCMBuffer, to url: URL) throws {
        if file == nil {
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: b.format.sampleRate,
                AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ], commonFormat: b.format.commonFormat, interleaved: b.format.isInterleaved)
        }
        try file?.write(from: b)
    }

    private final class Collector: @unchecked Sendable {
        var buffers: [AVAudioPCMBuffer] = []
        var finished = false
    }

    private func render(_ u: AVSpeechUtterance) async -> [AVAudioPCMBuffer] {
        let box = Collector()
        return await withCheckedContinuation { c in
            synth.write(u) { buffer in
                guard !box.finished else { return }
                // Пустой буфер означает конец фразы.
                if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 { box.buffers.append(pcm) }
                else { box.finished = true; c.resume(returning: box.buffers) }
            }
        }
    }
}
