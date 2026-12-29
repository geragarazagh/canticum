import SwiftUI

// The pages of covers: Home, albums, artists; the page of an album; what stands at the side.

/// A cover with two lines under it. A press opens it; a song plays.
struct TileView: View {
    private var lib: Library { .shared }
    var tile: Tile, side: CGFloat
    /// What goes on after a song: the row it stands in.
    var songs: [Track]? = nil, source = Source.search("")
    @State private var over = false
    var body: some View {
        switch tile {
        case .disc(let d):
            plain(d.title, d.sub, to: lib.proper(.disc(d))) { Cover(url: d.art, side: side) }.contextMenu {
                DiscMenu(d: d)
            }
        case .star(let s):
            plain(s.artist.name, s.sub, to: .artist(s.artist), middle: true) { Round(url: s.art, side: side) }
                .contextMenu {
                    PlaceMenu(to: .artist(s.artist), name: s.artist.name)
                    Divider()
                    FollowItem(a: s.artist, art: s.art)
                }
        case .song(let t):
            Button {
                lib.player.play(t, from: songs ?? [t], source)
            } label: {
                words(t.title, t.artist) {
                    Cover(url: t.art, side: side).overlay { if over { Mark(icon: "play.fill", side: side) } }
                }
            }.buttonStyle(.plain).hand().onHover { over = $0 }
                .contextMenu { SongMenu(songs: [t], list: songs ?? [t], source: source, inPlaylist: nil) }
        }
    }
    private struct Mark: View {
        var icon: String, side: CGFloat
        var body: some View {
            RoundedRectangle(cornerRadius: side * 0.08, style: .continuous).fill(.black.opacity(0.4)).overlay {
                Image(systemName: icon).font(.system(size: side * 0.22)).foregroundStyle(.white)
            }
        }
    }
    private func plain<V: View>(
        _ name: String, _ sub: String, to s: Screen, middle: Bool = false, @ViewBuilder _ pic: () -> V
    ) -> some View {
        Button {
            lib.open(s)
        } label: {
            words(name, sub, middle: middle, pic)
        }.buttonStyle(.plain).hand().onHover { lib.nav.point(.screen(s, name), $0) }
    }
    private func words<V: View>(_ name: String, _ sub: String, middle: Bool = false, @ViewBuilder _ pic: () -> V)
        -> some View
    {
        VStack(alignment: middle ? .center : .leading, spacing: 2) {
            pic().padding(.bottom, 5)
            Text(name).font(.system(size: z(13), weight: .medium)).lineLimit(2)
            // A line never begins with the dot between two words.
            if !sub.isEmpty {
                Text(sub.replacing(" •", with: "\u{a0}•")).font(.system(size: z(12))).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }.multilineTextAlignment(middle ? .center : .leading).frame(width: side, alignment: middle ? .top : .topLeading)
            .contentShape(.rect)
    }
}
struct DiscMenu: View {
    private var lib: Library { .shared }
    var d: Disc
    var body: some View {
        PlaceMenu(to: lib.proper(.disc(d)), name: d.title)
        if d.list != nil, !d.isAuto, lib.active != nil, !lib.owns(d) {
            Divider()
            KeepItem(d: d)
        }
    }
}
struct KeepItem: View {
    private var lib: Library { .shared }
    var d: Disc, who: Person? = nil
    var body: some View {
        let on = lib.keeps(d, who)
        Button(on ? "Remove from Library" : "Add to Library", systemImage: on ? "minus.circle" : "plus.circle") {
            lib.keep(d, !on, who)
        }
    }
}
struct FollowItem: View {
    private var lib: Library { .shared }
    var a: Artist, art: String?
    var body: some View {
        if a.id != nil, lib.active != nil {
            let on = lib.follows(a)
            Button(
                on ? "Unsubscribe" : "Subscribe",
                systemImage: on ? "person.crop.circle.badge.minus" : "person.crop.circle.badge.plus"
            ) { lib.follow(a, art, !on) }
        }
    }
}

/// Covers in rows, as many as the width takes.
struct Covers: View {
    var tiles: [Tile]
    static var side: CGFloat { z(148) }
    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(.adaptive(minimum: Self.side, maximum: Self.side + z(40)), spacing: z(20), alignment: .top)
            ], alignment: .leading, spacing: z(24)
        ) { ForEach(tiles) { TileView(tile: $0, side: Self.side) } }.padding(20)
    }
}
struct CoverPage: View {
    var tiles: [Tile], icon: String
    var body: some View {
        if tiles.isEmpty { Blank(icon: icon, name: "Nothing Found") } else { ScrollView { Covers(tiles: tiles) } }
    }
}

/// YouTube Music's own Home, row by row. What is pressed there plays, and no list grows by itself.
struct HomeView: View {
    private var lib: Library { .shared }
    var p: Person
    var body: some View {
        let f = lib.front(p)
        if f.rows.isEmpty {
            if let why = f.fault {
                Broken(why: why, aged: Fault.isAged(why)) { lib.front(p, anew: true) }
            } else {
                Wait()
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: z(30)) {
                    ForEach(f.rows) { RowView(row: $0) }
                    if f.next != nil {
                        if let why = f.fault {
                            HStack {
                                Text(why).foregroundStyle(.secondary)
                                Button("Try Again") { lib.again(p) }
                            }.padding(.horizontal, 20)
                        } else {
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity).onAppear { lib.more(p) }.id(
                                f.rows.count)
                        }
                    }
                }.padding(.vertical, 20)
            }
        }
    }
}
private struct RowView: View {
    private var lib: Library { .shared }
    var row: Row
    var body: some View {
        let songs = row.songs
        let source = Source.row(row.title)
        VStack(alignment: .leading, spacing: z(10)) {
            VStack(alignment: .leading, spacing: 1) {
                if !row.over.isEmpty {
                    Text(row.over).font(.system(size: z(11), weight: .medium)).foregroundStyle(.secondary)
                }
                Text(row.title).font(.system(size: z(20), weight: .bold))
            }.padding(.horizontal, 20)
            ScrollView(.horizontal) {
                if songs.count == row.tiles.count, songs.count > 3 {
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(z(48)), spacing: 0), count: 4), spacing: z(20)) {
                        ForEach(songs) { SongLine(t: $0, songs: songs, source: source).frame(width: z(300)) }
                    }.padding(.horizontal, 20).frame(height: z(192))
                } else {
                    LazyHStack(alignment: .top, spacing: z(20)) {
                        ForEach(row.tiles) {
                            TileView(tile: $0, side: Covers.side, songs: songs, source: source)
                        }
                    }.padding(.horizontal, 20)
                }
            }
        }
    }
}
/// A song outside a table: its cover, its name, whose it is.
struct SongLine: View {
    private var lib: Library { .shared }
    var t: Track, songs: [Track], source: Source
    @State private var over = false
    var body: some View {
        let p = lib.player
        let now = p.current?.video == t.video
        HStack(spacing: 10) {
            Button {
                now ? p.press() : p.play(t, from: songs, source)
            } label: {
                PlayCover(t: t, side: z(38), over: over, now: now)
            }.buttonStyle(.plain).hand().accessibilityLabel(now && p.playing ? "Pause" : "Play")
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: z(5)) {
                    Text(t.title).font(.system(size: z(13), weight: now ? .semibold : .regular)).foregroundStyle(
                        now ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
                    ).lineLimit(1)
                    Explicit(t: t, size: z(12))
                }
                Text(t.artist).font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.contentShape(.rect).onHover { over = $0 }.onTapGesture(count: 2) {
            if !now { p.play(t, from: songs, source) }
        }
        .contextMenu { SongMenu(songs: [t], list: songs, source: source, inPlaylist: nil) }.draggable(Drawn(song: t))
    }
}
/// The cover of a row with what a press on it does.
struct PlayCover: View {
    var t: Track, side: CGFloat, over: Bool, now: Bool
    var body: some View {
        let p = Library.shared.player
        Cover(url: t.art, side: side).overlay {
            if now || over {
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.black.opacity(0.55))
                    if now, p.loading {
                        ProgressView().controlSize(.small).colorScheme(.dark)
                    } else {
                        Image(
                            systemName: !now || (over && !p.playing)
                                ? "play.fill" : over ? "pause.fill" : p.playing ? "speaker.wave.2.fill" : "speaker.fill"
                        ).font(.system(size: z(13))).foregroundStyle(.white)
                    }
                }
            }
        }
    }
}

/// An album, or a playlist of somebody else's: its cover, what is told of it, the songs. It all goes up together, as an
/// artist's page does.
struct DiscView: View {
    private var lib: Library { .shared }
    var disc: Disc, page: DiscPage, sleeve: Sleeve
    @State private var room: CGFloat = 0
    var body: some View {
        Scrolled(
            songs: lib.sifted(lib.songs(disc)), all: lib.songs(disc), source: .disc(disc.id),
            kind: disc.isCast ? .show(own: disc.isShow) : .disc(album: disc.isAlbum),
            under: lib.sift.isEmpty && !disc.isCast ? disc.id : nil,
            more: page.more == nil ? nil : { lib.moreEpisodes(disc) }, stopped: sleeve.cut, ready: sleeve.opened,
            hungry: !lib.sift.isEmpty,
            again: { lib.moreEpisodes(disc, again: true) }
        ) { head }.onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            room = $0
        }
    }
    private var head: some View {
        // With big letters in a small window the buttons have no place beside the cover: they stand under it.
        let d = page.disc
        let songs = lib.songs(disc)
        let close = room < z(380)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 24) {
                Press(name: "Cover") {
                    if let a = d.art { lib.look(a, d.title) }
                } label: {
                    Cover(url: d.art, side: min(z(180), max(120, room * 0.3)).rounded())
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(d.title).font(.system(size: z(28), weight: .bold)).lineLimit(3).textSelection(.enabled)
                    HStack(spacing: 0) {
                        ForEach(Array(page.artists.enumerated()), id: \.offset) { i, a in
                            if i > 0 { Text(", ").foregroundStyle(.secondary) }
                            Way(name: a.name, to: a.id == nil ? nil : .artist(a), help: "Go to Artist")
                        }
                    }.font(.system(size: z(17), weight: .medium))
                    Text([page.line, page.length].filter { !$0.isEmpty }.joined(separator: " • ")).font(
                        .system(size: z(13))
                    ).foregroundStyle(.secondary)
                    if let why = sleeve.short {
                        Text(why).font(.system(size: z(13))).foregroundStyle(.secondary)
                    }
                    if !close { buttons(d, songs).padding(.top, 8) }
                }
                Spacer(minLength: 0)
            }
            if close { buttons(d, songs) }
            if !page.text.isEmpty {
                Telling(text: ArtistPage.About.plain(page.text), tint: .secondaryLabelColor).frame(
                    maxWidth: z(760), alignment: .leading)
            }
        }.padding(20)
    }
    private func buttons(_ d: Disc, _ songs: [Track]) -> some View {
        // In a narrow page the signs alone.
        let bare = room < z(560)
        return HStack(spacing: bare ? 4 : 10) {
            Button {
                lib.player.play(all: songs, .disc(d.id), shuffled: false)
            } label: {
                Pill(name: bare ? "" : "Play", icon: "play.fill")
            }.buttonStyle(.plain).hand().disabled(songs.isEmpty)
            if !d.isCast {
                Button {
                    lib.player.play(all: songs, .disc(d.id), shuffled: true)
                } label: {
                    Pill(name: bare ? "" : "Shuffle", icon: "shuffle")
                }.buttonStyle(.plain).hand().help("Shuffle").accessibilityLabel("Shuffle").disabled(songs.isEmpty)
            }
            if d.list != nil, !d.isAuto, lib.active != nil, !lib.owns(d) {
                let on = lib.keeps(d)
                Tool(
                    name: on ? "Remove from Library" : "Add to Library",
                    icon: on ? "checkmark.circle.fill" : "plus.circle", on: on
                ) { lib.keep(d, !on) }
            }
            // Of a podcast only what one will hear: an episode by its own menu.
            if !songs.isEmpty, !d.isCast { SaveTool(songs: songs) { lib.shelve(d) } }
            if !sleeve.opened, !disc.isCast || page.more == nil { ProgressView().controlSize(.small) }
        }.fixedSize()
    }
}
/// The arrow of a page: all its songs to the disk.
private struct SaveTool: View {
    var songs: [Track], asked: () -> Void = {}
    var body: some View {
        let shelf = Shelf.shared
        let s = shelf.state(songs)
        let n = KeepSign.name(s, done: "Show in Finder")
        Button {
            switch s {
            case .no:
                asked()
                shelf.want(shelf.missing(songs))
            case .on: shelf.cancel(songs)
            case .stopped: shelf.goOn(songs)
            case .yes: NSWorkspace.shared.activateFileViewerSelecting(songs.compactMap { shelf.file($0.video)?.url })
            }
        } label: {
            KeepSign(state: s).foregroundStyle(.secondary).frame(width: z(34), height: z(34)).contentShape(.rect)
        }
        .buttonStyle(.plain).hand().help(n).accessibilityLabel(n).contextMenu { FileItems(songs: songs) }
    }
}

/// A head and the songs under it, scrolled as one: the table has its whole height, and the page follows the arrow keys
/// itself.
struct Scrolled<H: View>: View {
    private var lib: Library { .shared }
    var songs: [Track], all: [Track], source: Source, kind: SongTable.Kind
    var under: String?  // the playlist whose like stand under the songs
    var more: (() -> Void)?  // the list has more of them: asked for when its end is near
    var ready: Bool, hungry: Bool  // it may be asked for more; all of it is wanted, however far its end is
    var stopped: String?, again: () -> Void  // why they did not come, told where they would stand
    @State private var near = false
    @ViewBuilder var top: H
    @State private var place = ScrollPosition()
    @State private var seen = CGRect.zero
    @State private var head: CGFloat = 0
    init(
        songs: [Track], all: [Track], source: Source, kind: SongTable.Kind, under: String? = nil,
        more: (() -> Void)? = nil, stopped: String? = nil, ready: Bool = true, hungry: Bool = false,
        again: @escaping () -> Void = {},
        @ViewBuilder top: () -> H
    ) {
        self.more = more
        self.stopped = stopped
        self.ready = ready
        self.hungry = hungry
        self.again = again
        self.under = under
        self.songs = songs
        self.all = all
        self.source = source
        self.kind = kind
        self.top = top()
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                top.frame(maxWidth: .infinity, alignment: .leading).onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    head = $0
                }
                if !songs.isEmpty {
                    SongTable(songs: songs, all: all, source: source, kind: kind).scrollDisabled(true)
                        .scrollEdgeEffectHidden(true, for: .top).frame(
                            height: SongTable.heading + CGFloat(songs.count) * SongTable.row)
                }
                if let stopped {
                    HStack {
                        Text(stopped).foregroundStyle(.secondary)
                        Button("Try Again", action: again)
                    }.padding(20)
                } else if more != nil {
                    ProgressView().controlSize(.small).padding(20)
                }
                if let under, !lib.under(under).lists.isEmpty { Alike(id: under, edge: 20).padding(.vertical, z(24)) }
            }
        }
        .scrollPosition($place)
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentSize.height - $0.visibleRect.maxY < 1200
        } action: {
            near = $1
        }
        .onChange(of: [near || hungry ? 1 : 0, ready ? 1 : 0, all.count], initial: true) {
            if near || hungry, ready { more?() }
        }
        .onScrollGeometryChange(for: CGRect.self) { g in
            let v = g.visibleRect
            let i = g.contentInsets
            return CGRect(x: 0, y: v.minY + i.top, width: v.width, height: v.height - i.top - i.bottom)
        } action: {
            seen = $1
        }
        // Go to Current Song: once the page has its songs and its size stands still (the head is measured twice).
        .task(id: [lib.reveal ?? "", "\(head) \(seen.height) \(songs.count)"]) {
            guard let r = lib.reveal, head > 0, seen.height > 0, let i = songs.firstIndex(where: { $0.id == r }) else {
                return
            }
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let top = head + SongTable.heading
            let end = max(0, top + CGFloat(songs.count) * SongTable.row - seen.height)
            place.scrollTo(y: min(end, max(0, top + (CGFloat(i) + 0.5) * SongTable.row - seen.height / 2)))
            lib.reveal = nil
        }
        .onChange(of: lib.picked) {
            guard lib.picked.count == 1, let i = songs.firstIndex(where: { lib.picked.contains($0.id) }) else { return }
            let y = head + SongTable.heading + CGFloat(i) * SongTable.row
            if y < seen.minY {
                place.scrollTo(y: y)
            } else if y + SongTable.row > seen.maxY {
                place.scrollTo(y: y + SongTable.row - seen.height)
            }
        }
    }
}

// MARK: at the side

struct SideView: View {
    private var lib: Library { .shared }
    var side: Side, room: CGFloat  // room: the width of the list and this together; the list keeps the larger part
    var body: some View {
        Group {
            switch side {
            case .queue: QueueView()
            case .lyrics: LyricsView(size: z(17)).padding(.horizontal, 18)
            }
        }.frame(width: min(y(290), max(220, room * 0.42)).rounded()).frame(maxHeight: .infinity)
    }
}
/// What comes next, in the order it comes: drawn to another place, taken out, a double click plays it at once.
struct QueueView: View {
    private var lib: Library { .shared }
    @State private var picked: Set<String> = []
    var body: some View {
        let p = lib.player
        let l = Array(p.coming.prefix(300))
        if l.isEmpty {
            Blank(icon: "list.bullet", name: "Nothing Next")
        } else {
            List(selection: $picked) {
                ForEach(l) { t in
                    HStack(spacing: 10) {
                        Cover(url: t.art, side: z(32))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: z(5)) {
                                Text(t.title).font(.system(size: z(13))).lineLimit(1)
                                Explicit(t: t, size: z(12))
                            }
                            Text(t.artist).font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }.padding(.vertical, 1).opacity(p.refused[t.video] == nil ? 1 : 0.4).contentShape(.rect)
                }.onMove { a, b in lib.queued("Move in Queue") { p.moveQueue(a, b) } }.dropDestination(for: Drawn.self)
                { d, i in lib.queued("Add to Queue") { p.put(d.map(\.song), at: i) } }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: String.self) { ids in
                let some = l.filter { ids.contains($0.id) }
                if let t = some.first {
                    if some.count == 1 { Button("Play", systemImage: "play") { p.jump(t) } }
                    Button("Remove from Queue", systemImage: "minus.circle") { drop(ids) }
                    Divider()
                    Menu("Add to Playlist", systemImage: "plus") { PlaylistChoice(songs: some) }
                    if some.count == 1 {
                        Divider()
                        LeadItems(t: t)
                    }
                    Divider()
                }
                Button("Clear Queue", systemImage: "xmark") { drop(Set(p.coming.map(\.id))) }
            } primaryAction: { ids in
                if let t = l.first(where: { ids.contains($0.id) }) { p.jump(t) }
            }
            .onDeleteCommand { drop(picked) }
        }
    }
    private func drop(_ ids: Set<String>) {
        withAnimation(Motion.move) { lib.queued("Remove from Queue") { lib.player.dropQueue(ids) } }
        picked = []
    }
}

/// The words of the song: the line being sung is lit and kept in the middle; a press on a line goes there. Scrolled by
/// hand, they stay where they were put for some seconds.
struct LyricsView: View {
    private var lib: Library { .shared }
    var size: CGFloat, middle = false
    @State private var now: Int?
    @State private var held = Date.distantPast
    @State private var place = ScrollPosition(idType: Int.self)
    var body: some View {
        let s = lib.sung
        if let l = s.lyrics {
            ScrollView {
                VStack(alignment: .leading, spacing: size * 0.7) {
                    ForEach(Array(l.lines.enumerated()), id: \.offset) { i, x in
                        let on = !l.timed || now == i
                        Text(x.text.isEmpty ? "♪" : x.text).font(
                            .system(size: size, weight: l.timed ? .semibold : .regular)
                        ).opacity(on ? 1 : 0.4).animation(Motion.over, value: on)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            .modifier(Leads(to: x.start)).id(i)
                    }
                    if !l.source.isEmpty {
                        Text(l.source).font(.system(size: max(11, size * 0.6))).opacity(0.5).padding(.top, size)
                    }
                }.scrollTargetLayout().padding(.vertical, size * 1.5).textSelection(.disabled)
            }
            .scrollIndicators(.never).scrollPosition($place, anchor: .center).id(s.video)
            .onScrollPhaseChange { _, p in if p == .interacting || p == .decelerating { held = .now } }
            .background { if l.timed { Beat(now: $now) } }
            .onChange(of: now, initial: true) {
                if let now, held < .now - 4 { withAnimation(Motion.move) { place.scrollTo(id: now, anchor: .center) } }
            }
        } else if s.failed {
            VStack(spacing: 12) {
                Text("The lyrics did not come.")
                Button("Try Again") { lib.lyricsAgain() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if s.known || lib.player.current == nil {
            Image(systemName: "quote.bubble").font(.system(size: 44)).opacity(0.25).frame(
                maxWidth: .infinity, maxHeight: .infinity
            ).accessibilityLabel("No Lyrics")
        } else {
            Wait()
        }
    }
    /// Reads the clock apart, so that the words are drawn anew at a new line only, not five times a second.
    private struct Beat: View {
        @Binding var now: Int?
        var body: some View {
            let p = Library.shared.player.place
            let l = Library.shared.sung.line(at: p.seconds)
            Color.clear.onChange(of: l, initial: true) { now = l }
        }
    }
    private struct Leads: ViewModifier {
        var to: Double?
        func body(content: Content) -> some View {
            if let to { content.hand().onTapGesture { Library.shared.player.seek(to) } } else { content }
        }
    }
}

/// The first thing seen: with no account there is nothing else to do.
struct Welcome: View {
    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(
                true)
            Button("Sign In with Google") { Library.shared.signIn(nil) }.controlSize(.large).buttonStyle(
                .borderedProminent)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
