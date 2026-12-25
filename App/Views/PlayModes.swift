import SwiftUI

/// Выбор порядка песен и повтора.
struct PlayModes: View {
    @EnvironmentObject private var deck: Deck

    var body: some View {
        Form {
            Section("Порядок песен") {
                ForEach(PlayOrder.allCases) { o in
                    row(o.icon, o.title, o.about, deck.prefs.playOrder == o) { deck.setOrder(o) }
                }
            }
            Section("Повтор") {
                ForEach(RepeatMode.allCases, id: \.self) { r in
                    row(r.icon, r.title, r.about, deck.prefs.repeatMode == r) { deck.prefs.repeatMode = r }
                }
            }
        }
    }

    private func row(_ icon: String, _ title: String, _ about: String, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 26).foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    Text(about).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Очередь в том порядке, в котором песни действительно прозвучат.
struct QueueList: View {
    @EnvironmentObject private var deck: Deck

    var body: some View {
        ScrollViewReader { reader in
            List {
                NavigationLink { PlayModes().navigationTitle("Режим").navigationBarTitleDisplayMode(.inline) } label: {
                    Label("\(deck.prefs.playOrder.short), \(deck.prefs.repeatMode.short)", systemImage: deck.prefs.playOrder.icon)
                }
                ForEach(deck.order) { t in
                    let now = deck.track?.id == t.id
                    Button { deck.jump(to: t) } label: {
                        HStack(spacing: 12) {
                            TrackArt(track: t, size: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).lineLimit(1).foregroundStyle(now ? Color.accentColor : .primary)
                                Text(t.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if now { Image(systemName: "speaker.wave.2.fill").font(.caption).foregroundStyle(.tint) }
                            else if t.duration > 0 { Text(clock(t.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).deleteDisabled(now)
                }
                .onMove { deck.moveInOrder($0, $1) }
                .onDelete { deck.removeFromOrder($0) }
            }
            .listStyle(.plain)
            .onAppear { if let id = deck.track?.id { reader.scrollTo(id, anchor: .center) } }
        }
        .toolbar { ToolbarItem(placement: .topBarLeading) { EditButton() } }
    }
}
