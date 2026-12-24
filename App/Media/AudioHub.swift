import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// Источник звука, которым можно управлять с экрана блокировки и наушников.
@MainActor
protocol AudioSource: AnyObject {
    var isActive: Bool { get }
    /// true: на экране блокировки кнопки ±15 секунд, false: переключение дорожек.
    var usesSkipButtons: Bool { get }
    var canSeek: Bool { get }
    func play()
    func pause()
    func next()
    func previous()
    func skip(seconds: Double)
    func seek(to seconds: Double)
}

/// Следит, чтобы книга, музыка и радио не звучали одновременно, и принимает системные команды.
@MainActor
final class AudioHub: ObservableObject {
    static let shared = AudioHub()

    enum Kind { case book, deck, video }
    @Published private(set) var kind = Kind.book

    private(set) weak var current: AudioSource?
    private var resumeAfterInterruption = false
    var pauseOnUnplug = true

    private init() {
        setupRemote()
        observe()
    }

    func take(_ source: AudioSource, kind: Kind) {
        if let old = current, old !== source, old.isActive { old.pause() }
        current = source
        // Видео живёт на своём экране, поэтому полоска внизу продолжает показывать книгу или музыку.
        if kind != .video { self.kind = kind }
        let c = MPRemoteCommandCenter.shared()
        c.skipForwardCommand.isEnabled = source.usesSkipButtons
        c.skipBackwardCommand.isEnabled = source.usesSkipButtons
        c.changePlaybackPositionCommand.isEnabled = source.canSeek
    }

    /// Экран видео закрыт: кнопки наушников больше не должны его включать.
    func release(_ source: AudioSource) {
        guard current === source else { return }
        current = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func pauseAll() { if let c = current, c.isActive { c.pause() } }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ action: @escaping @MainActor (AudioSource) -> Void) {
            cmd.addTarget { _ in
                Task { @MainActor in if let s = AudioHub.shared.current { action(s) } }
                return .success
            }
        }
        on(c.playCommand) { $0.play() }
        on(c.pauseCommand) { $0.pause() }
        on(c.stopCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.isActive ? $0.pause() : $0.play() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        on(c.skipForwardCommand) { $0.skip(seconds: 15) }
        on(c.skipBackwardCommand) { $0.skip(seconds: -15) }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in AudioHub.shared.current?.seek(to: t) }
            return .success
        }
    }

    private func observe() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in
                let hub = AudioHub.shared
                if type == .began {
                    hub.resumeAfterInterruption = hub.current?.isActive ?? false
                    hub.pauseAll()
                } else if hub.resumeAfterInterruption {
                    hub.resumeAfterInterruption = false
                    if options.contains(.shouldResume) { hub.current?.play() }
                }
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            let reason = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            // Наушники вынули: останавливаемся, чтобы не играть вслух на весь вагон.
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in if AudioHub.shared.pauseOnUnplug { AudioHub.shared.pauseAll() } }
        }
    }
}

/// Хранит настройки в UserDefaults. Новые поля получают значения по умолчанию, старые не теряются.
enum Stored {
    static func load<T: Codable>(_ key: String, fallback: T) -> T {
        guard let old = UserDefaults.standard.data(forKey: key) else { return fallback }
        return merge(old, into: fallback)
    }

    static func merge<T: Codable>(_ old: Data, into fallback: T) -> T {
        guard let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(fallback)) as? [String: Any],
              let saved = try? JSONSerialization.jsonObject(with: old) as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: base.merging(saved) { $1 }),
              let value = try? JSONDecoder().decode(T.self, from: data) else { return fallback }
        return value
    }

    static func save<T: Codable>(_ value: T, _ key: String) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key) }
    }
}
