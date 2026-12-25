import SwiftUI
import UIKit
import CoreMotion

/// Решает, как держать экран видео: по форме ролика, по наклону телефона и по кнопке.
struct TurnRule {
    /// auto, tilt, wide или tall (VideoPrefs.turn).
    var mode = "auto"
    private(set) var side = UIInterfaceOrientation.portrait
    /// Последнее уверенное положение телефона в руке.
    private var pose: UIInterfaceOrientation?
    private var manual = false

    init(mode: String = "auto") { self.mode = mode }

    /// Экран открыт или настройка изменилась. Без подсказки размера остаётся текущее положение.
    mutating func start(_ mode: String, video: CGSize) {
        self.mode = mode
        manual = false
        switch mode {
        case "wide": side = wide
        case "tall": side = .portrait
        case "tilt": side = pose ?? .portrait
        default: fit(video)
        }
    }

    /// Стал известен размер ролика.
    mutating func fit(_ video: CGSize) {
        guard mode == "auto", !manual, video.width > 0, video.height > 0 else { return }
        side = video.width > video.height * 1.05 ? wide : .portrait
    }

    /// Кнопка: горизонтально или вертикально.
    mutating func toggle() {
        manual = true
        side = side.isLandscape ? .portrait : wide
    }

    /// Показания датчика наклона. Реагирует только на смену положения: если ролик сам лёг горизонтально,
    /// а телефон держат прямо, экран обратно не прыгнет.
    mutating func tilt(x: Double, y: Double) {
        let now: UIInterfaceOrientation
        if x < -0.78 { now = .landscapeRight } else if x > 0.78 { now = .landscapeLeft } else if y < -0.78 { now = .portrait } else { return }
        guard now != pose else { return }
        let first = pose == nil
        pose = now
        switch mode {
        case "tall": return
        case "wide": if now.isLandscape { side = now }
        case "auto": if now.isLandscape || !first { side = now }
        default: side = now
        }
    }

    private var wide: UIInterfaceOrientation { if let pose, pose.isLandscape { return pose }; return side.isLandscape ? side : .landscapeRight }
}

/// Поворачивает экран приложения, даже если в iPhone включена блокировка поворота.
@MainActor
final class ScreenTurn: ObservableObject {
    static let shared = ScreenTurn()
    /// Что сейчас разрешено всему приложению, спрашивает AppDelegate.
    private(set) static var allowed = UIInterfaceOrientationMask.allButUpsideDown

    @Published private(set) var isWide = false
    private var rule = TurnRule()
    private let motion = CMMotionManager()
    private var isOn = false
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    func open(_ mode: String, video: CGSize) {
        guard isPhone else { return }
        isOn = true
        rule = TurnRule(mode: mode)
        if motion.isAccelerometerAvailable, !motion.isAccelerometerActive {
            motion.accelerometerUpdateInterval = 0.2
            motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let a = data?.acceleration else { return }
                MainActor.assumeIsolated { self?.change { $0.tilt(x: a.x, y: a.y) } }
            }
        }
        rule.start(mode, video: video)
        apply()
    }
    func use(_ mode: String, video: CGSize) { change { $0.start(mode, video: video) } }
    func fit(_ video: CGSize) { change { $0.fit(video) } }
    func toggle() { change { $0.toggle() } }

    func close() {
        guard isOn else { return }
        isOn = false
        motion.stopAccelerometerUpdates()
        isWide = false
        Self.allowed = .portrait
        turn(.portrait)
        // Дальше экран снова слушается самого iPhone.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, !self.isOn else { return }
            Self.allowed = .allButUpsideDown
            self.refresh()
        }
    }

    private func change(_ body: (inout TurnRule) -> Void) {
        guard isOn else { return }
        let before = rule.side
        body(&rule)
        if rule.side != before { apply() }
    }

    private func apply() {
        isWide = rule.side.isLandscape
        let mask: UIInterfaceOrientationMask
        switch rule.side { case .landscapeLeft: mask = .landscapeLeft; case .landscapeRight: mask = .landscapeRight; default: mask = .portrait }
        Self.allowed = mask
        turn(mask)
    }

    private var scene: UIWindowScene? {
        let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return all.first { $0.activationState == .foregroundActive } ?? all.first
    }
    private func refresh() {
        for w in scene?.windows ?? [] {
            var c = w.rootViewController
            while let now = c { now.setNeedsUpdateOfSupportedInterfaceOrientations(); c = now.presentedViewController }
        }
    }
    private func turn(_ mask: UIInterfaceOrientationMask) {
        refresh()
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
