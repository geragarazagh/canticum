import SwiftUI
import UniformTypeIdentifiers

/// The rows an account has above its playlists, in their order. Home and Liked Music are everybody's; albums, artists,
/// podcasts and one's own uploads stand there while there are any.
struct Spot: Identifiable {
    var id: String, name: String, icon: String, to: Screen
    @MainActor static func all(_ p: Person) -> [Spot] {
        let h = Library.shared.has[p] ?? Has()
        func row(_ key: String, _ name: String, _ icon: String, _ to: Screen) -> Spot {
            Spot(id: p.id + " " + key, name: name, icon: icon, to: to)
        }
        return [
            row("home", "Home", "house", .home(p)),
            row("liked", "Liked Music", "hand.thumbsup", .playlist(Playlist.liked(p))),
        ]
            + (h.albums.isEmpty ? [] : [row("albums", "Albums", "square.stack", .albums(p))])
            + (h.stars.isEmpty ? [] : [row("artists", "Artists", "music.microphone", .artists(p))])
            + (h.casts.isEmpty ? [] : [row("podcasts", "Podcasts", "dot.radiowaves.left.and.right", .podcasts(p))])
            + (Library.shared.playlist(Playlist.uploads(p)) == nil
                ? [] : [row("uploads", "Uploads", "square.and.arrow.up", .playlist(Playlist.uploads(p)))])
    }
}

/// The accounts one under another, as the mailboxes in Mail and as in Vidimus: nobody switches between them. With one
/// account its name says nothing.
struct Sidebar: View {
    private var lib: Library { .shared }
    var body: some View {
        ForEach(lib.people, id: \.id) { c in
            let p = Person(c.id)
            Section {
                ForEach(Spot.all(p).filter { !lib.hidden.contains($0.id) }) { SpotRow(s: $0, p: p).tag($0.to) }
            } header: {
                if lib.people.count > 1 { Text(c.name).font(.system(size: y(11), weight: .semibold)) }
            }
            Section {
                ForEach(lib.rows(p)) { ListRow(p: $0).tag(Screen.playlist($0.id)) }.onMove {
                    lib.movePlaylists($0, $1, of: p)
                }
                if lib.naming == "", lib.active == p {
                    HStack(spacing: 10) {
                        Cover(url: nil, side: y(28))
                        NameField(was: "")
                    }.padding(.vertical, 3)
                }
            }
        }
        // The Mac's own, no account's, as in Vidimus.
        if !Shelf.shared.have.isEmpty {
            Section {
                HStack(spacing: y(7)) {
                    Image(systemName: "arrow.down.circle").foregroundStyle(.tint).frame(width: y(18))
                    Text("Downloads").lineLimit(1)
                    Spacer(minLength: 0)
                    if lib.player.source == .files { Speaker2() }
                }.font(.system(size: y(13))).padding(.vertical, max(0, y(13) - 13)).contentShape(.rect).onHover {
                    lib.nav.point(.screen(.downloads, "Downloads"), $0)
                }.badge(Text("\(Shelf.shared.have.count)")).tag(Screen.downloads)
            }
        }
    }
}
private struct SpotRow: View {
    private var lib: Library { .shared }
    var s: Spot, p: Person
    var body: some View {
        let list = if case .playlist(let id) = s.to { lib.playlist(id) } else { nil as Playlist? }
        HStack(spacing: y(7)) {
            Image(systemName: s.icon).foregroundStyle(.tint).frame(width: y(18))
            Text(s.name).lineLimit(1)
            Spacer(minLength: 0)
            if let list, lib.player.source == .playlist(list.id) { Speaker2() }
        }
        .font(.system(size: y(13))).padding(.vertical, max(0, y(13) - 13)).contentShape(.rect).onHover {
            lib.nav.point(.screen(s.to, s.name), $0)
        }
        .modifier(Takes(on: list?.isLiked == true) { if let list { lib.add($0, to: list.id) } })
        // An empty one too: a row of a sidebar without a badge keeps the system's size of letters whatever is asked of
        // it (macOS 27.2).
        .badge(list.flatMap { $0.tracks.isEmpty ? nil : Text("\($0.tracks.count)") })
    }
}
/// What plays comes from here.
struct Speaker2: View {
    var body: some View {
        Image(systemName: Library.shared.player.playing ? "speaker.wave.2.fill" : "speaker.fill").font(
            .system(size: y(11))
        ).foregroundStyle(.secondary).accessibilityLabel("Playing")
    }
}

/// A playlist in the sidebar, and the line in which it gets its name.
struct ListRow: View {
    private var lib: Library { .shared }
    var p: Playlist
    var body: some View {
        HStack(spacing: 10) {
            Cover(url: p.art, side: y(28))
            if lib.naming == p.id { NameField(was: p.title) } else { Text(p.title).lineLimit(1) }
            Spacer(minLength: 4)
            if lib.player.source == .playlist(p.id) { Speaker2() }
            if lib.isNew(p) {
                ProgressView().controlSize(.mini)
            } else {
                Text("\(p.tracks.count)").foregroundStyle(.secondary).monospacedDigit()
            }
        }.padding(.vertical, 3).font(.system(size: y(13))).contentShape(.rect).onHover {
            if !lib.isNew(p) { lib.nav.point(.screen(.playlist(p.id), p.title), $0) }
        }
        .modifier(Takes(on: p.mine && !lib.isNew(p)) { lib.add($0, to: p.id) })
    }
}
/// It comes back by View, Show in Sidebar.
struct Hide: View {
    var key: String
    var body: some View {
        Button("Hide from Sidebar", systemImage: "eye.slash") {
            withAnimation(Motion.move) { _ = Library.shared.hidden.insert(key) }
        }
    }
}

// MARK: songs drawn by the mouse

/// A song drawn out of a list: into a playlist in the sidebar, to another place of its own list, into the queue; for
/// other apps it is its link.
/// Its type is declared in Info.plist: one macOS does not know is taken by nobody.
struct Drawn: Codable, Transferable {
    var song: Track
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.geragaraza.canticum.song"))
        ProxyRepresentation { URL(string: "https://music.youtube.com/watch?v=\($0.song.video)")! }
    }
}
struct Takes: ViewModifier {
    var on: Bool
    var act: ([Track]) -> Void
    @State private var over = false
    func body(content: Content) -> some View {
        if on {
            content.background {
                if over {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.tint.opacity(0.35)).padding(
                        .horizontal, -6
                    ).padding(.vertical, -2)
                }
            }
            .dropDestination(for: Drawn.self) { l, _ in
                act(l.map(\.song))
                return !l.isEmpty
            } isTargeted: {
                over = $0
            }
        } else {
            content
        }
    }
}
