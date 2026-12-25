import SwiftUI

func timeText(_ seconds: Double) -> String {
    let m = Int(seconds / 60)
    if m < 1 { return "меньше минуты" }
    return m < 60 ? "\(m) мин" : "\(m / 60) ч \(m % 60) мин"
}

func clock(_ seconds: Double) -> String {
    let s = max(0, Int(seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

func speedText(_ v: Double) -> String {
    String(format: "%.2f", v).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: ".", with: ",") + "×"
}

struct CoverView: View {
    let book: BookMeta
    @EnvironmentObject private var library: Library

    private var colors: [Color] {
        let sum = book.title.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }
        let hue = Double(sum) / 360
        return [Color(hue: hue, saturation: 0.55, brightness: 0.62), Color(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.34)]
    }

    var body: some View {
        Color.clear
            .aspectRatio(0.68, contentMode: .fit)
            .overlay {
                if let image = library.cover(of: book) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    GeometryReader { g in
                        ZStack(alignment: .topLeading) {
                            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                            VStack(alignment: .leading, spacing: g.size.width * 0.05) {
                                Text(book.title).font(.system(size: g.size.width * 0.13, weight: .bold, design: .serif)).lineLimit(5)
                                    .minimumScaleFactor(0.6)
                                Text(book.author).font(.system(size: g.size.width * 0.08)).opacity(0.85).lineLimit(2)
                            }
                            .foregroundStyle(.white)
                            .padding(g.size.width * 0.1)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
            .accessibilityHidden(true)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject private var player: Player
    let open: () -> Void
    var close: () -> Void = {}

    var body: some View {
        if let book = player.book {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        CoverView(book: book).frame(width: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(player.chapter?.title ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Открыть книгу \(book.title)")
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Пауза" : "Слушать")
                Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 30, height: 44) }
                    .accessibilityLabel("Убрать полоску")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }
}
