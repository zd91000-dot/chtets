import Foundation
import AVFoundation
import MediaPlayer
import UIKit

enum SleepMode: Equatable { case off, minutes(Int), endOfChapter }

/// Плеер: читает книгу по предложениям системным или нейронным голосом.
@MainActor
final class Player: NSObject, ObservableObject {
    @Published private(set) var book: BookMeta?
    @Published private(set) var chapters: [Chapter] = []
    @Published private(set) var chapterIndex = 0
    @Published private(set) var sentences: [Sentence] = []
    @Published private(set) var sentenceIndex = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isPreparing = false
    /// Слово внутри абзаца, которое звучит сейчас (только системные голоса).
    @Published private(set) var wordRange: NSRange?
    @Published private(set) var sleep = SleepMode.off
    @Published private(set) var sleepRemaining = 0
    @Published var errorText: String?

    private let library: Library
    private let settings: AppSettings

    private let synth = AVSpeechSynthesizer()
    private var utterances: [ObjectIdentifier: Int] = [:]
    private var engine = AVAudioEngine()
    private var node = AVAudioPlayerNode()
    private var nodeRate = 0.0
    private var scheduled: [Int] = []
    private var producer: Task<Void, Never>?
    private var producerDone = false
    /// Увеличивается при каждой остановке, чтобы отбрасывать запоздавшие события.
    private var session = 0
    private var nextToQueue = 0
    private var resumeAfterInterruption = false
    private var sleepTask: Task<Void, Never>?
    private var offsets: [Int] = [0]
    private var artwork: MPMediaItemArtwork?

    init(library: Library, settings: AppSettings) {
        self.library = library
        self.settings = settings
        super.init()
        synth.delegate = self
        engine.attach(node)
        setupRemote()
        observeAudio()
    }

    // MARK: Состояние

    var chapter: Chapter? { chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil }
    var currentSentence: Sentence? { sentences.indices.contains(sentenceIndex) ? sentences[sentenceIndex] : nil }
    var language: String { book?.language ?? "ru" }
    var voiceID: String { settings.voice(for: language) }

    var chapterFraction: Double {
        guard let total = offsets.last, total > 0, sentenceIndex < offsets.count else { return 0 }
        return Double(offsets[sentenceIndex]) / Double(total)
    }
    var position: Position { Position(chapter: chapterIndex, sentence: sentenceIndex, fraction: chapterFraction) }

    /// Около 15 знаков в секунду на обычной скорости.
    private func seconds(_ chars: Int) -> Double { Double(chars) / 15 / settings.prefs.speed }
    var chapterDuration: Double { seconds(offsets.last ?? 0) }
    var bookRemaining: Double {
        guard var b = book else { return 0 }
        b.position = position
        return seconds(Int(Double(b.totalLength) * (1 - b.progress)))
    }

    // MARK: Открытие и навигация

    func open(_ meta: BookMeta) {
        if book?.id == meta.id { return }
        stopAudio()
        isPlaying = false
        setSleep(.off)
        guard let content = library.content(of: meta) else { errorText = "Не удалось открыть текст книги."; return }
        book = meta
        chapters = content
        artwork = library.cover(of: meta).map { img in MPMediaItemArtwork(boundsSize: img.size) { _ in img } }
        load(chapter: min(meta.position.chapter, content.count - 1), sentence: meta.position.sentence)
        library.markOpened(meta.id)
    }

    func close(ifBook id: UUID) {
        guard book?.id == id else { return }
        pause()
        book = nil
        chapters = []
        sentences = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func load(chapter: Int, sentence: Int) {
        chapterIndex = max(0, chapter)
        sentences = SentenceSplitter.split(chapters[chapterIndex].paragraphs)
        offsets = [0]
        for s in sentences { offsets.append(offsets.last! + s.range.length) }
        sentenceIndex = max(0, min(sentence, sentences.count - 1))
        wordRange = nil
        savePosition()
    }

    func go(chapter: Int, sentence: Int = 0) {
        guard chapters.indices.contains(chapter) else { return }
        let was = isPlaying
        stopAudio()
        load(chapter: chapter, sentence: sentence)
        if was { start() }
    }

    func go(sentence: Int) { go(chapter: chapterIndex, sentence: sentence) }

    func go(paragraph: Int) {
        if let i = sentences.firstIndex(where: { $0.paragraph >= paragraph }) { go(sentence: i) }
    }

    func seek(fraction: Double) {
        let target = Int(fraction * Double(offsets.last ?? 0))
        go(sentence: max(0, (offsets.lastIndex { $0 <= target } ?? 0)))
    }

    /// Перемотка примерно на указанное число секунд, минимум на одно предложение.
    func skip(seconds s: Double) {
        guard !sentences.isEmpty else { return }
        let target = offsets[sentenceIndex] + Int(s * 15 * settings.prefs.speed)
        if s < 0, sentenceIndex == 0 {
            if chapterIndex > 0 { go(chapter: chapterIndex - 1, sentence: Int.max) }
            return
        }
        if target >= offsets.last! { nextChapter(); return }
        var i = offsets.lastIndex { $0 <= max(0, target) } ?? 0
        i = s > 0 ? max(i, sentenceIndex + 1) : min(i, sentenceIndex - 1)
        go(sentence: i)
    }

    func nextChapter() { go(chapter: chapterIndex + 1) }
    func previousChapter() { go(chapter: sentenceIndex > 1 ? chapterIndex : max(0, chapterIndex - 1)) }

    // MARK: Воспроизведение

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard book != nil, !sentences.isEmpty else { return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playback, mode: .spokenAudio)
            try s.setActive(true)
        } catch { errorText = "Не удалось включить звук: \(error.localizedDescription)"; return }
        stopAudio()
        start()
    }

    func pause() {
        stopAudio()
        isPlaying = false
        savePosition()
        updateNowPlaying()
    }

    /// Применить новый голос или скорость сразу, с текущего предложения.
    func reloadVoice() {
        guard isPlaying else { return }
        stopAudio()
        start()
    }

    private func start() {
        session += 1
        isPlaying = true
        nextToQueue = sentenceIndex
        if voiceID.hasPrefix("neural:") { startNeural(key: String(voiceID.dropFirst(7))) } else { topUpSystem() }
        updateNowPlaying()
    }

    private func stopAudio() {
        session += 1
        producer?.cancel()
        producer = nil
        scheduled = []
        utterances = [:]
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
        node.stop()
        engine.pause()
        isPreparing = false
        wordRange = nil
    }

    private func chapterFinished() {
        if sleep == .endOfChapter {
            setSleep(.off)
            if chapterIndex + 1 < chapters.count { stopAudio(); load(chapter: chapterIndex + 1, sentence: 0) }
            pause()
        } else if chapterIndex + 1 < chapters.count {
            go(chapter: chapterIndex + 1)
        } else {
            pause()
            if let id = book?.id { library.setPosition(Position(chapter: chapterIndex, sentence: sentenceIndex, fraction: 1), for: id) }
        }
    }

    private func spoken(_ s: Sentence) -> String {
        SpokenText.prepare(s.text, language: language, rules: settings.prefs.rules)
    }

    private func reached(_ i: Int) {
        guard sentenceIndex != i else { return }
        sentenceIndex = i
        wordRange = nil
        savePosition()
        updateNowPlaying()
    }

    // MARK: Системный голос

    /// Держим в очереди несколько фраз: так нет пауз и чтение не обрывается в фоне.
    private func topUpSystem() {
        while utterances.count < 3, nextToQueue < sentences.count {
            let i = nextToQueue
            nextToQueue += 1
            let text = spoken(sentences[i])
            guard SpokenText.isSpeakable(text) else { continue }
            let u = AVSpeechUtterance(string: text)
            u.voice = AVSpeechSynthesisVoice(identifier: voiceID) ?? AVSpeechSynthesisVoice(language: language)
            u.rate = SpokenText.systemRate(settings.prefs.speed)
            u.pitchMultiplier = Float(settings.prefs.pitch)
            u.postUtteranceDelay = sentences[i].endsParagraph ? 0.3 : 0.05
            utterances[ObjectIdentifier(u)] = i
            synth.speak(u)
        }
        if utterances.isEmpty { chapterFinished() }
    }

    // MARK: Нейроголос

    private func startNeural(key: String) {
        let token = session
        producerDone = false
        isPreparing = true
        let speed = settings.prefs.speed
        producer = Task { [weak self] in
            var failures = 0
            while let self, self.session == token, self.nextToQueue < self.sentences.count {
                if self.scheduled.count >= 4 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    continue
                }
                let i = self.nextToQueue
                self.nextToQueue += 1
                let s = self.sentences[i]
                let text = self.spoken(s)
                guard SpokenText.isSpeakable(text) else { continue }
                let buffer = await NeuralTTS.shared.synthesize(text, voice: key, speed: speed,
                                                               pause: s.endsParagraph ? 0.45 : 0.2)
                guard self.session == token else { return }
                guard let buffer else {
                    failures += 1
                    if failures >= 3 {
                        self.pause()
                        self.errorText = "Нейроголос не запустился. Выберите другой голос."
                        return
                    }
                    continue
                }
                failures = 0
                self.schedule(buffer, index: i, token: token)
            }
            guard let self, self.session == token else { return }
            self.producerDone = true
            if self.scheduled.isEmpty { self.chapterFinished() }
        }
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, index: Int, token: Int) {
        do {
            if nodeRate != buffer.format.sampleRate {
                engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
                nodeRate = buffer.format.sampleRate
            }
            if !engine.isRunning { try engine.start() }
        } catch {
            pause()
            errorText = "Не удалось запустить звук: \(error.localizedDescription)"
            return
        }
        if scheduled.isEmpty { reached(index); isPreparing = false }
        scheduled.append(index)
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.bufferPlayed(token) }
        }
        if !node.isPlaying { node.play() }
    }

    private func bufferPlayed(_ token: Int) {
        guard token == session, !scheduled.isEmpty else { return }
        scheduled.removeFirst()
        if let next = scheduled.first { reached(next) }
        else if producerDone { chapterFinished() }
        else { isPreparing = true }
    }

    // MARK: Таймер сна

    func setSleep(_ mode: SleepMode) {
        sleepTask?.cancel()
        sleep = mode
        sleepRemaining = 0
        guard case .minutes(let m) = mode else { return }
        let end = Date().addingTimeInterval(Double(m) * 60)
        sleepRemaining = m * 60
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.sleepRemaining = max(0, Int(end.timeIntervalSinceNow))
                if self.sleepRemaining == 0 {
                    self.sleep = .off
                    self.pause()
                    return
                }
            }
        }
    }

    // MARK: Закладки и сохранение

    func addBookmark() {
        guard let id = book?.id, let s = currentSentence else { return }
        library.addBookmark(Bookmark(position: position, chapterTitle: chapter?.title ?? "",
                                     snippet: String(s.text.prefix(140))), to: id)
    }

    private func savePosition() {
        if let id = book?.id { library.setPosition(position, for: id) }
    }

    // MARK: Экран блокировки и наушники

    private func updateNowPlaying() {
        guard let book else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: chapter?.title ?? book.title,
            MPMediaItemPropertyAlbumTitle: book.title,
            MPMediaItemPropertyArtist: book.author.isEmpty ? book.title : book.author,
            MPMediaItemPropertyPlaybackDuration: chapterDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: chapterDuration * chapterFraction,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            cmd.addTarget { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        on(c.playCommand) { $0.play() }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.nextTrackCommand) { $0.nextChapter() }
        on(c.previousTrackCommand) { $0.previousChapter() }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        on(c.skipForwardCommand) { $0.skip(seconds: 15) }
        on(c.skipBackwardCommand) { $0.skip(seconds: -15) }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let time = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in
                guard let self, self.chapterDuration > 0 else { return }
                self.seek(fraction: time / self.chapterDuration)
            }
            return .success
        }
    }

    private func observeAudio() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            let shouldResume = options.contains(.shouldResume)
            Task { @MainActor in
                guard let self else { return }
                if type == .began {
                    self.resumeAfterInterruption = self.isPlaying
                    if self.isPlaying { self.pause() }
                } else if self.resumeAfterInterruption {
                    self.resumeAfterInterruption = false
                    if shouldResume { self.play() }
                }
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            // Наушники вынули: останавливаемся, чтобы не читать вслух на весь вагон.
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in if let self, self.isPlaying { self.pause() } }
        }
        nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying, self.voiceID.hasPrefix("neural:"), !self.engine.isRunning else { return }
                self.nodeRate = 0
                self.reloadVoice()
            }
        }
        nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if let self, !self.isPlaying { NeuralTTS.shared.unload() } }
        }
    }
}

extension Player: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        Task { @MainActor in if let i = self.utterances[id] { self.reached(i) } }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        Task { @MainActor in
            guard self.utterances.removeValue(forKey: id) != nil else { return }
            self.topUpSystem()
        }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange,
                                       utterance u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u), text = u.speechString
        Task { @MainActor in
            // Если текст менялся словарём, позиции слов не совпадают: подсвечиваем только фразу.
            guard let i = self.utterances[id], i < self.sentences.count, self.sentences[i].text == text else { return }
            self.wordRange = NSRange(location: self.sentences[i].range.location + r.location, length: r.length)
        }
    }
}
