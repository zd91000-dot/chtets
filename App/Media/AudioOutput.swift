import AVFoundation
import SwiftUI
import AVKit

/// Куда сейчас идёт звук. Список устройств показывает сама iOS: другим способом она переключать не разрешает.
@MainActor
final class AudioOutput: ObservableObject {
    static let shared = AudioOutput()
    @Published private(set) var name = ""
    @Published private(set) var icon = "iphone"
    @Published private(set) var note = ""

    private init() {
        refresh()
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in AudioOutput.shared.refresh() }
        }
    }

    func refresh() {
        let session = AVAudioSession.sharedInstance()
        let ports = session.currentRoute.outputs
        guard let first = ports.first else { name = "Не определено"; icon = "speaker.slash"; note = ""; return }
        let kind = Self.describe(first.portType)
        name = first.portType == .builtInSpeaker ? "Динамик телефона" : ports.map(\.portName).joined(separator: ", ")
        icon = kind.icon
        let khz = session.sampleRate / 1000
        let rate = khz > 0 ? (khz == khz.rounded() ? String(format: "%.0f кГц", khz) : String(format: "%.1f кГц", khz).replacingOccurrences(of: ".", with: ",")) : ""
        note = [kind.text, rate].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    nonisolated static func describe(_ type: AVAudioSession.Port) -> (text: String, icon: String) {
        switch type {
        case .builtInSpeaker: return ("", "iphone")
        case .headphones: return ("Провод", "headphones")
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return ("Bluetooth", "headphones")
        case .airPlay: return ("AirPlay", "airplayaudio")
        case .carAudio: return ("Автомобиль", "car")
        case .HDMI: return ("HDMI", "tv")
        case .usbAudio: return ("USB, внешний ЦАП", "cable.connector")
        case .lineOut: return ("Линейный выход", "hifispeaker")
        default: return ("", "speaker.wave.2")
        }
    }
}

/// Прозрачная кнопка системного выбора устройства поверх всей строки.
private struct RouteTap: UIViewRepresentable {
    let video: Bool
    let taps: Int
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = video
        v.tintColor = .clear
        v.activeTintColor = .clear
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        guard taps != context.coordinator.seen else { return }
        context.coordinator.seen = taps
        v.subviews.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
    }
    final class Seen { var seen = 0 }
    func makeCoordinator() -> Seen { Seen() }
}

struct OutputSection: View {
    @ObservedObject private var output = AudioOutput.shared
    @State private var taps = 0

    var body: some View {
        Section {
            Button { taps += 1 } label: {
                HStack(spacing: 12) {
                    Image(systemName: output.icon).font(.title3).foregroundStyle(.tint).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(output.name).foregroundStyle(Color.primary)
                        if !output.note.isEmpty { Text(output.note).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text("Выбрать")
                }
                .contentShape(Rectangle())
                .background(RouteTap(video: false, taps: taps).allowsHitTesting(false))
            }
            .accessibilityLabel("Устройство для звука: \(output.name). Выбрать другое")
        } header: { Text("Где воспроизводить") } footer: { Text("Откроется список подключённых устройств: телефон, наушники, колонки, AirPlay. Новые Bluetooth-устройства сначала подключите в настройках iPhone.") }
        .onAppear { output.refresh() }
    }
}
