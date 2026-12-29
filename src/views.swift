import SwiftUI

struct Cover: View {
    let url: String?, side: CGFloat
    @State private var image: NSImage? = nil
    @State private var of: String? = nil  // whose picture that is
    init(url: String?, side: CGFloat) {
        self.url = url
        self.side = side
    }
    var body: some View {
        // 0.08 of the side is the rounding of YouTube Music's own covers, never less than 3 pt; the hairline keeps a
        // #222 cover visible on the dark window.
        let shape = RoundedRectangle(cornerRadius: max(3, side * 0.08), style: .continuous)
        let px = Int(side * 2)
        Group {
            if let i = image ?? Pictures.shared.ready(url, px) {
                Image(nsImage: i).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: side, height: side).clipShape(shape).overlay(
            shape.strokeBorder(.primary.opacity(0.18), lineWidth: 0.5)
        )
        .task(id: Pictures.Wish(url: url, px: px)) {
            // Bigger letters: the small one stands until the big one comes; another song's never does.
            image = Pictures.shared.ready(url, px) ?? (of == url ? image : nil)
            of = url
            if let i = await Pictures.shared.wait(url, px) { image = i }
        }
        .accessibilityHidden(true)
    }
}

/// What a song answers to a right click, the same in every place it is shown.
struct SongMenu: View {
    private var lib: Library { .shared }
    var songs: [Track], list: [Track], source: Source, inPlaylist: String?
    var playing = false  // the song in the player: it plays already
    var body: some View {
        if let first = songs.first {
            if playing {
                LikeItems(t: first)
                Divider()
                if case .playlist? = lib.player.source {
                    Button("Show in Playlist", systemImage: "music.note.list") { lib.goToCurrent() }
                }
            } else {
                Button("Play", systemImage: "play") { lib.player.play(first, from: list, source) }
                let queued = Set(lib.player.queued.map(\.id))
                if songs.allSatisfy({ queued.contains($0.id) }) {
                    Button("Do Not Play Next", systemImage: "text.badge.minus") {
                        lib.queued("Do Not Play Next") { lib.player.unqueue(songs) }
                    }
                } else if lib.player.current != nil {
                    Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        lib.queued("Play Next") { lib.player.playNext(songs) }
                    }
                    Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") {
                        lib.queued("Add to Queue") { lib.player.queue(songs) }
                    }
                }
            }
            Divider()
            Menu("Add to Playlist", systemImage: "plus") { PlaylistChoice(songs: songs) }
            Divider()
            if songs.count == 1 {
                LeadItems(t: first)
            } else {
                Button("Copy \(songs.count) Links", systemImage: "link") { lib.copy(songs) }
            }
            Divider()
            FileItems(songs: songs)
            if let inPlaylist, lib.playlist(inPlaylist)?.takes == true {
                Divider()
                Button(
                    lib.playlist(inPlaylist)?.isLiked == true ? "Remove from Liked Music" : "Remove from Playlist",
                    systemImage: "minus.circle"
                ) { lib.remove(Set(songs.map(\.id)), from: inPlaylist) }
            } else if songs.contains(where: { $0.upload != nil }) {
                Divider()
                Button("Delete from YouTube Music…", systemImage: "trash") {
                    lib.unloading = songs.filter { $0.upload != nil }
                }
            }
        }
    }
}
/// To the disk, or off it.
struct FileItems: View {
    var songs: [Track]
    var body: some View {
        let shelf = Shelf.shared
        let line = Set(shelf.waiting.map(\.video))
        let away = songs.filter { shelf.have[$0.video] == nil }
        let on = away.filter { line.contains($0.video) }
        let here = songs.count - away.count
        if away.count > on.count {
            Button(
                songs.count == 1 ? "Download" : "Download \(away.count - on.count)", systemImage: "arrow.down.circle"
            ) { shelf.want(away) }
        }
        if !on.isEmpty { Button("Stop Download", systemImage: "stop.circle") { shelf.cancel(on) } }
        if here > 0 {
            Button(
                songs.count == 1 ? "Remove Download" : here == 1 ? "Remove 1 Download" : "Remove \(here) Downloads",
                systemImage: "trash"
            ) { shelf.remove(Set(songs.map(\.video)).intersection(shelf.have.keys), Library.shared.undo) }
        }
    }
}
/// Where a song leads: its album, its artists, its link, its file.
struct LeadItems: View {
    private var lib: Library { .shared }
    var t: Track
    var body: some View {
        let who = t.artists.filter { $0.id != nil }
        if let id = t.albumID, lib.screen != .disc(Disc(id: id, title: "")) {
            let d = Disc(id: id, title: t.album ?? "", art: t.art)
            Button(
                d.isShow ? "Go to Podcast" : "Go to Album",
                systemImage: d.isShow ? "dot.radiowaves.left.and.right" : "square.stack"
            ) { lib.open(.disc(d)) }
        }
        if who.count == 1 {
            Button("Go to Artist", systemImage: "music.microphone") { lib.open(.artist(who[0])) }
        } else if who.count > 1 {
            Menu("Go to Artist", systemImage: "music.microphone") {
                ForEach(who, id: \.self) { a in Button(a.name) { lib.open(.artist(a)) } }
            }
        }
        LinkItems(address: "https://music.youtube.com/watch?v=\(t.video)")
        if let f = Shelf.shared.file(t.video) {
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
        }
    }
}
struct LikeItems: View {
    private var lib: Library { .shared }
    var t: Track
    var body: some View {
        if lib.active != nil {
            let l = lib.liking(t)
            Button(
                l == .like ? "Remove Like" : "Like", systemImage: l == .like ? "hand.thumbsup.fill" : "hand.thumbsup"
            ) { lib.rate(t, .like) }
            Button(
                l == .dislike ? "Remove Dislike" : "Dislike",
                systemImage: l == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown"
            ) { lib.rate(t, .dislike) }
        }
    }
}
/// What a tab's menu has besides its link: nothing here.
struct LeafMenu: View {
    var t: Leaf
    var body: some View { EmptyView() }
}
struct PlaylistChoice: View {
    private var lib: Library { .shared }
    var songs: [Track]
    var body: some View {
        Button("New Playlist", systemImage: "plus") { lib.new(with: songs) }
        Divider()
        ForEach(lib.playlists.filter { $0.mine && $0.who == lib.active && !lib.isNew($0) }) { p in
            // as the Playlist column says it, another upload of the song too
            let there = songs.allSatisfy { s in lib.homes(s).contains { $0.id == p.id } }
            // A tick where the song already is; a second copy is not offered.
            Toggle(p.title, isOn: .init(get: { there }, set: { _ in lib.add(songs, to: p.id) })).disabled(there)
        }
    }
}
struct ListMenu: View {
    private var lib: Library { .shared }
    var p: Playlist
    var body: some View {
        let shelf = Shelf.shared
        let state = shelf.state(p.tracks)
        if !p.tracks.isEmpty {
            Button("Play", systemImage: "play") {
                lib.player.play(all: lib.songs(p.id), .playlist(p.id), shuffled: false)
            }
            Button("Shuffle", systemImage: "shuffle") {
                lib.player.play(all: lib.songs(p.id), .playlist(p.id), shuffled: true)
            }
            Divider()
        }
        Button("Open in New Tab", systemImage: "plus.square.on.square") { lib.aside(.playlist(p.id), name: p.title) }
        Button("Open Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
            lib.open(.playlist(p.id))
            lib.whole = .playlist(p.id)
        }
        Renew()  // its songs fill the window, so over them there is no empty place to press
        // The heads only turn a sort round; the way back to the order made on YouTube is here.
        if lib.sorts[p.id] != nil { Button("Playlist Order", systemImage: "list.number") { lib.sort(p.id, nil) } }
        Divider()
        switch state {
        case .no: Button("Download", systemImage: "arrow.down.circle") { shelf.want(shelf.missing(p.tracks)) }
        case .on: Button("Stop Download", systemImage: "stop.circle") { shelf.cancel(p.tracks) }
        case .stopped: Button("Go On Downloading", systemImage: "arrow.down.circle") { shelf.goOn(p.tracks) }
        case .yes:
            if !p.tracks.isEmpty {
                Button("Remove Downloads", systemImage: "trash") { shelf.remove(Set(p.tracks.map(\.video)), lib.undo) }
            }
        }
        if let a = lib.address(.playlist(p.id)) { LinkItems(address: a) }
        Divider()
        if p.mine {
            Button("Rename", systemImage: "pencil") { lib.naming = p.id }
            Button("Change Cover…", systemImage: "photo") { lib.chooseCover(p) }
            if let now = p.privacy {
                Picker("Privacy", systemImage: "lock", selection: Binding(get: { now }, set: { lib.show(p, to: $0) })) {
                    Text("Private").tag("PRIVATE")
                    Text("Unlisted").tag("UNLISTED")
                    Text("Public").tag("PUBLIC")
                }.pickerStyle(.menu)
            }
            Button("Delete Playlist…", systemImage: "trash") { lib.doomed = p }
        } else if p.isLiked || p.isUploads {
            if let who = p.who { Hide(key: who.id + (p.isLiked ? " liked" : " uploads")) }
        } else {
            KeepItem(
                d: Disc(id: "VL" + Playlist.real(p.id), title: p.title, art: p.art, list: Playlist.real(p.id)),
                who: p.who)
        }
    }
}

/// A heading as SwiftUI's table wants it. The sorting itself is the library's: a playlist's name is not in the song.
struct Order: SortComparator, Hashable {
    var by: Column, order: SortOrder
    init(_ by: Column, _ order: SortOrder = .forward) {
        self.by = by
        self.order = order
    }
    func compare(_: Track, _: Track) -> ComparisonResult { .orderedSame }
}

/// Refresh by the right button wherever nothing else answers it; the tab's own menu and ⌘R do the same.
private struct Renew: View {
    var body: some View { Button("Refresh", systemImage: "arrow.clockwise") { Library.shared.refresh(asked: true) } }
}

struct SongTable: View {
    private var lib: Library { .shared }
    enum Kind: Equatable {
        case playlist(String)
        case artist, search
        case disc(album: Bool)
        case show(own: Bool)  // a podcast; not its own page: episodes of several
        var isShow: Bool { if case .show = self { true } else { false } }
        case files
    }
    static var row: CGFloat { z(38) + 8 }
    // measured: a row is its cell, 38, and 8 of the table's own; the artist's page gives the table its whole height
    static let heading: CGFloat = 38
    // all: what goes on after a song chosen among those the words in the field have left
    var songs: [Track], all: [Track]? = nil, source: Source, kind: Kind
    private var line: [Track] { all ?? songs }
    /// It is the song in the player: this very place of the list that plays, or the same song in another list.
    private func plays(_ t: Track) -> Bool {
        guard let c = lib.player.current else { return false }
        return c.id == t.id || (c.video == t.video && lib.player.source != source)
    }
    var on = true  // the playlist's table lies hidden under a search: the selection is then not its own
    @State private var beneath: String?  // the row the pointer is in
    // the table is made once this is known: it keeps the widths its columns are born with
    @State private var wide: CGFloat = 0
    /// What the words share after the figures have theirs; `part` of it.
    private func share(_ part: CGFloat, _ least: CGFloat) -> CGFloat {
        max(least, (wide - z(full && !album ? 172 : full ? 104 : 52) - 110) * part)
    }
    /// With big letters in a small window the name needs the place more than the year and the plays.
    private var full: Bool { wide > z(wideKind ? 720 : 560) }
    /// The biggest letters or a panel at the side: the artist stands under the name, as in the queue, or the name had
    /// no place at all.
    private var narrow: Bool { wide < z(wideKind ? 460 : 330) }
    private var tiny: Bool { wide < z(190) }  // the name and nothing else
    // the cell of that row the pointer is in: going to the next one, its coming may be told before the leaving
    @State private var spot: Column?

    private var key: String {
        switch kind {
        case .playlist(let id): id
        case .artist: "artist"
        case .search: "search"
        case .files: "downloads"
        case .disc, .show: if case .disc(let id) = source { id } else { "" }
        }
    }
    private var playlist: String? { if case .playlist(let id) = kind { id } else { nil } }
    private var album: Bool { if case .disc(true) = kind { true } else { false } }
    private var fixed: Bool {
        switch kind {
        case .disc, .show: true
        default: false
        }
    }
    /// What YouTube Music offers under a playlist, while the list stands there whole.
    private var under: String? { playlist.flatMap { all == nil || all?.count == songs.count ? $0 : nil } }
    private var offered: [Track] { under.map { lib.offered($0) } ?? [] }
    /// It is offered and does not stand in the playlist: every song read from one names it.
    private func isOffered(_ t: Track) -> Bool { playlist != nil && t.list == nil }
    /// One offered is tried out alone; any other brings the list with it.
    private func play(_ t: Track) {
        if let id = playlist, isOffered(t) {
            lib.player.play(t, from: [t], .offered(id))
        } else {
            lib.player.play(t, from: line, source)
        }
    }
    /// Songs are put in another order by the mouse while the list stands in its own order and whole.
    private var loose: String? {
        playlist.flatMap { id in
            lib.playlist(id)?.mine == true && lib.sorts[id] == nil && (all == nil || all?.count == songs.count)
                ? id : nil
        }
    }
    private var sort: Binding<[Order]> {
        .init(
            get: {
                (lib.sorts[key]
                    ?? (key == "artist"
                        ? Sort(by: .plays, up: false) : key == "downloads" ? Sort(by: .artist, up: true) : nil))
                    .map { [Order($0.by, $0.up ? .forward : .reverse)] } ?? []
            },
            set: {
                if let n = $0.first {
                    // An album, a podcast, somebody else's list has an order of its own, and no menu to come back to it
                    // by: the third press does.
                    // Plays, and the days of episodes, begin with the highest.
                    let falls = n.by == .plays || (n.by == .released && kind.isShow)
                    if fixed, let o = lib.sorts[key], o.by == n.by, o.up == falls {
                        lib.sort(key, nil)
                        return
                    }
                    lib.sort(key, Sort(by: n.by, up: n.order == .forward))
                }
            })
    }
    // Figures have one width in every list and stand at the same distance from the right edge; the words share the
    // rest.
    // What and whose, then when, how loved, how long. The artist's page has no Artist: there the playlist stands in its
    // place.
    var body: some View {
        let here = playlist.map { Screen.playlist($0) }
        let picked = Binding(get: { here.map { lib.picked($0) } ?? lib.picked }, set: { if on { lib.picked = $0 } })
        ScrollViewReader { scroll in
            Group {
                if wide == 0 {
                    Color.clear
                } else if case .show = kind {
                    Table(of: Track.self, selection: picked, sortOrder: sort) {
                        TableColumn("Title", sortUsing: Order(.title)) { title($0) }.width(
                            min: 130, ideal: max(130, wide - z(narrow ? 64 : 164) - 90))
                        if !narrow {
                            TableColumn("Released", sortUsing: Order(.released, .reverse)) {
                                figure($0, .released, $0.day)
                            }.width(z(100))
                        }
                        if !tiny {
                            TableColumn("Time", sortUsing: Order(.time)) {
                                figure($0, .time, $0.seconds == 0 ? "" : $0.time)
                            }.width(z(64))
                        }
                    } rows: {
                        rows
                    }
                } else if wideKind {
                    Table(of: Track.self, selection: picked, sortOrder: sort) {
                        TableColumn("Title", sortUsing: Order(.title)) { title($0) }.width(
                            min: 130, ideal: share(0.54, 130))
                        if !narrow {
                            TableColumn("Artist", sortUsing: Order(.artist)) { artist($0) }.width(
                                min: 80, ideal: share(0.3, 80))
                        }
                        TableColumn("Playlist", sortUsing: Order(.playlist)) { t in cell(t, .playlist) { Home(song: t) }
                        }.width(min: 54, ideal: share(0.16, 54))
                        if full {
                            TableColumn("Released", sortUsing: Order(.released)) { figure($0, .released, $0.year) }
                                .width(z(68))
                            TableColumn("Plays", sortUsing: Order(.plays, .reverse)) {
                                figure($0, .plays, $0.plays.map(short) ?? "")
                            }.width(z(52))
                        }
                        if !tiny {
                            TableColumn("Time", sortUsing: Order(.time)) {
                                figure($0, .time, $0.seconds == 0 ? "" : $0.time)
                            }.width(z(52))
                        }
                    } rows: {
                        rows
                    }
                } else {
                    let own = playlist == nil
                    Table(of: Track.self, selection: picked, sortOrder: sort) {
                        TableColumn("Title", sortUsing: Order(.title)) { title($0) }.width(
                            min: 130, ideal: share(album ? 0.78 : 0.63, 130))
                        if !narrow {
                            TableColumn(own ? "Playlist" : "Artist", sortUsing: Order(own ? .playlist : .artist)) { t in
                                if own { cell(t, .playlist) { Home(song: t) } } else { artist(t) }
                            }.width(min: 80, ideal: share(album ? 0.22 : 0.37, 80))
                        }
                        // Of what one has uploaded YouTube knows neither.
                        if full, playlist?.hasPrefix("MLPT-") != true {
                            if !album {
                                TableColumn("Released", sortUsing: Order(.released)) { figure($0, .released, $0.year) }
                                    .width(z(68))
                            }
                            TableColumn("Plays", sortUsing: Order(.plays, .reverse)) {
                                figure($0, .plays, $0.plays.map(short) ?? "")
                            }.width(z(52))
                        }
                        if !tiny {
                            TableColumn("Time", sortUsing: Order(.time)) {
                                figure($0, .time, $0.seconds == 0 ? "" : $0.time)
                            }.width(z(52))
                        }
                    } rows: {
                        rows
                    }
                }
            }
            // Columns that go away leave their place empty in a table that lives on: it is made anew, and shows the
            // song that plays.
            .id([narrow, tiny])
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                let had = wide
                let was = [narrow, tiny]
                wide = $0
                guard had > 0, was != [narrow, tiny], let n = songs.first(where: plays)?.id else { return }
                DispatchQueue.main.async { scroll.scrollTo(n, anchor: .center) }
            }
            .alternatingRowBackgrounds(.disabled)
            .contextMenu(forSelectionType: String.self) { ids in
                if ids.isEmpty {
                    Renew()
                } else {
                    let own = songs.filter { ids.contains($0.id) }
                    let new = offered.filter { ids.contains($0.id) }
                    if own.isEmpty, let playlist {
                        SongMenu(songs: new, list: new, source: .offered(playlist), inPlaylist: nil)
                    } else {
                        SongMenu(songs: own + new, list: line, source: source, inPlaylist: playlist)
                    }
                }
            } primaryAction: { ids in
                if let t = (songs + offered).first(where: { ids.contains($0.id) }),
                    lib.player.current?.id != t.id || !lib.player.playing
                {
                    play(t)
                }
            }
            .onDeleteCommand { if on { lib.removePicked() } }
            // The table is made only when the width is known, and takes a moment to have its rows.
            .task(id: wide == 0 ? nil : lib.reveal) {
                guard playlist != nil || kind == .files, on, wide > 0, let r = lib.reveal else { return }
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                scroll.scrollTo(r, anchor: .center)
                lib.reveal = nil
            }
        }
    }
    private var wideKind: Bool {
        switch kind {
        case .search, .disc(false), .files, .show: true
        default: false
        }
    }
    @TableRowBuilder<Track> private var rows: some TableRowContent<Track> {
        own
        if let id = under {
            let l = offered
            if !l.isEmpty {
                Section {
                    ForEach(l) { t in TableRow(t).draggable(Drawn(song: t)) }
                } header: {
                    OfferedHead(id: id)
                }
            }
            if !lib.under(id).lists.isEmpty {
                Section {
                    ForEach([Track]()) { TableRow($0) }  // the header alone: a section does not build without rows
                } header: {
                    Alike(id: id).padding(.top, z(24)).padding(.bottom, z(12))
                }
            }
        }
    }
    @TableRowBuilder<Track> private var own: some TableRowContent<Track> {
        if let id = loose {
            ForEach(songs) { t in TableRow(t).draggable(Drawn(song: t)) }
                .dropDestination(for: Drawn.self) { i, d in
                    // From this very list they change their place, from elsewhere they come into it.
                    let l = d.map(\.song)
                    let here = l.filter { s in songs.contains { $0.id == s.id } }
                    if here.isEmpty {
                        lib.add(l, to: id)
                    } else {
                        lib.arrange(
                            here.map(\.id),
                            before: songs[min(i, songs.count)...].first { s in !here.contains { $0.id == s.id } }?.id,
                            in: id)
                    }
                }
        } else {
            ForEach(songs) { t in TableRow(t).draggable(Drawn(song: t)) }
        }
    }
    private func cell<V: View>(_ t: Track, _ c: Column, @ViewBuilder _ v: () -> V) -> some View {
        v().font(.system(size: z(13))).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(.rect).onHover {
                if $0 {
                    beneath = t.id
                    spot = c
                } else if beneath == t.id, spot == c {
                    beneath = nil
                }
            }
    }
    private func title(_ t: Track) -> some View {
        let p = lib.player
        let now = plays(t)
        let over = beneath == t.id
        return cell(t, .title) {
            HStack(spacing: 10) {
                Button {
                    // The same song in another list: a press begins this one.
                    p.current?.id == t.id ? p.press() : play(t)
                } label: {
                    // On an album every cover would be the same: its number stands there, and turns into the sign under
                    // the pointer.
                    if album, let n = t.number {
                        ZStack {
                            if now, p.loading {
                                ProgressView().controlSize(.small)
                            } else if now || over {
                                Image(
                                    systemName: !now || (over && !p.playing)
                                        ? "play.fill"
                                        : over ? "pause.fill" : p.playing ? "speaker.wave.2.fill" : "speaker.fill"
                                ).font(.system(size: z(13))).foregroundStyle(
                                    now && !lib.picked.contains(t.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            } else {
                                Text("\(n)").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }.frame(width: z(32), height: z(32)).contentShape(.rect)
                    } else {
                        PlayCover(t: t, side: z(32), over: over, now: now)
                    }
                }
                .buttonStyle(.plain).hand().accessibilityLabel(now && p.playing ? "Pause" : "Play")
                VStack(alignment: .leading, spacing: 1) {
                    // The accent colour would vanish on the selected row.
                    HStack(spacing: z(5)) {
                        Text(t.title).fontWeight(now ? .semibold : .regular).foregroundStyle(
                            now && !lib.picked.contains(t.id)
                                ? AnyShapeStyle(.tint)
                                : p.refused[t.video] != nil
                                    ? AnyShapeStyle(.tertiary)
                                    : t.episode?.over == true ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)
                        ).lineLimit(1).help(p.refused[t.video] ?? t.episode?.text ?? "")
                        Explicit(t: t, size: z(12))
                    }
                    if case .show(let own) = kind {
                        // What it is about; among episodes of several, whose it is.
                        Text((own ? t.episode?.text : t.album) ?? "").font(.system(size: z(11))).foregroundStyle(
                            .secondary
                        ).lineLimit(1)
                    } else if narrow, kind != .artist, !album {
                        Names(artists: t.artists).font(.system(size: z(11))).foregroundStyle(.secondary)
                    }
                }
                if p.queued.contains(where: { $0.id == t.id }) {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward").font(.system(size: z(11)))
                        .foregroundStyle(.secondary).help("Plays next")
                }
                Spacer(minLength: 0)
                // Each has a place of its own, so that the signs stand one under another.
                if let playlist, isOffered(t) {
                    let name = "Add to \(lib.title(.playlist(playlist)))"
                    Button {
                        lib.add([t], to: playlist)
                    } label: {
                        Image(systemName: "plus").font(.system(size: z(13), weight: .medium)).foregroundStyle(
                            .secondary
                        ).frame(width: z(14) * 2 + 4, height: z(24)).contentShape(.rect)
                    }.buttonStyle(.plain).hand().help(name).accessibilityLabel(name)
                } else if !tiny {
                    HStack(spacing: 4) {
                        if !narrow || lib.likes(t), playlist.map({ lib.playlist($0)?.isLiked != true }) ?? true {
                            Image(systemName: "hand.thumbsup.fill").opacity(lib.likes(t) ? 1 : 0).accessibilityLabel(
                                "Liked"
                            ).accessibilityHidden(!lib.likes(t)).frame(width: z(14))
                        }
                        let here = Shelf.shared.have[t.video] != nil
                        Image(systemName: "arrow.down.circle.fill").opacity(here ? 1 : 0).accessibilityLabel(
                            "Downloaded"
                        ).accessibilityHidden(!here).frame(width: z(14))
                    }.font(.system(size: z(11))).foregroundStyle(.tertiary)
                }
            }.padding(.vertical, z(3))
        }
        // A song the pointer rests on for a tenth of a second is likely the next one pressed.
        .task(id: over) {
            if over, Shelf.shared.have[t.video] == nil, (try? await Task.sleep(for: .milliseconds(100))) != nil {
                await YouTube.shared.warm(t.video)
            }
        }
    }
    private func artist(_ t: Track) -> some View {
        cell(t, .artist) {
            // The name leads to its page, as a channel's does in Vidimus; the ways to the others are in the song's
            // menu.
            Names(artists: t.artists)
        }
    }
    private func figure(_ t: Track, _ c: Column, _ s: String) -> some View {
        cell(t, c) { Text(s).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }
    }
}
/// Over the songs offered under a playlist; others in their place by a press.
private struct OfferedHead: View {
    private var lib: Library { .shared }
    var id: String
    var body: some View {
        HStack(spacing: z(4)) {
            Text("Suggestions").font(.system(size: z(20), weight: .bold)).foregroundStyle(.primary)
            Tool(name: "Other Suggestions", icon: "arrow.clockwise", busy: lib.under(id).loading) {
                lib.suggestOthers(id)
            }
            Spacer(minLength: 0)
        }.padding(.top, z(24)).padding(.bottom, z(4))
    }
}
/// Playlists like this one, in a line, as a row of Home.
struct Alike: View {
    private var lib: Library { .shared }
    var id: String, edge: CGFloat = 0
    var body: some View {
        VStack(alignment: .leading, spacing: z(10)) {
            Text("Related Playlists").font(.system(size: z(20), weight: .bold)).foregroundStyle(.primary).padding(
                .horizontal, edge)
            ScrollView(.horizontal) {
                // Not a lazy one: in a row of a table, whatever reads a window by Accessibility took over a minute to
                // go through it (2026-12-29; so 10 s). There are ten of them.
                HStack(alignment: .top, spacing: z(20)) {
                    ForEach(lib.under(id).lists) { TileView(tile: .disc($0), side: Covers.side) }
                }.padding(.horizontal, edge)
            }.fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(.primary)
    }
}
private struct Names: View {
    var artists: [Artist]
    var body: some View {
        HStack(spacing: 0) {
            if let a = artists.first {
                Way(name: a.name, to: a.id == nil ? nil : .artist(a), help: "Go to Artist").layoutPriority(1)
            }
            if artists.count > 1 {
                Text(", " + artists.dropFirst().map(\.name).joined(separator: ", ")).foregroundStyle(.secondary)
                    .lineLimit(1).frame(minWidth: 0, alignment: .leading).clipped()
            }
        }
    }
}
/// Beside a found song: the playlists it is in, or a plus. Both open the choice of a playlist.
struct Home: View {
    private var lib: Library { .shared }
    var song: Track
    var body: some View {
        let h = lib.homes(song).map(\.title).joined(separator: ", ")
        Menu {
            PlaylistChoice(songs: [song])
        } label: {
            if h.isEmpty {
                Image(systemName: "plus").font(.system(size: z(13), weight: .medium)).frame(
                    width: z(24), height: z(24), alignment: .leading
                ).contentShape(.rect)
            } else {
                Text(h).lineLimit(1).contentShape(.rect)
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).hand().foregroundStyle(.secondary)
        .accessibilityLabel(h.isEmpty ? "Add to Playlist" : h).help(h)
    }
}

struct Round: View {
    let url: String?, side: CGFloat
    @State private var image: NSImage? = nil
    init(url: String?, side: CGFloat) {
        self.url = url
        self.side = side
    }
    var body: some View {
        Group { if let image { Image(nsImage: image).resizable().scaledToFill() } else { Circle().fill(.quaternary) } }
            .frame(width: side, height: side).clipShape(Circle())
            .task(id: Pictures.Wish(url: url, px: Int(side * 2))) {
                image = await Pictures.shared.wait(url, Int(side * 2)) ?? image
            }.accessibilityHidden(true)
    }
}

/// The line a song goes along, as in Apple Music: a press jumps there at once, a drag goes on from the pointer, and the
/// song follows when it is let go.
struct Scrub<V: View>: View {
    private var lib: Library { .shared }
    var least = 0.0  // on the whole screen a press on the line is a pause, so there only a drag moves the song
    var view: (Double) -> V
    var body: some View {
        let place = lib.player.place
        GeometryReader { g in
            view(place.part).contentShape(.rect).hand()
                .gesture(
                    DragGesture(minimumDistance: least).onChanged { d in
                        if place.length > 0 { place.held = min(1, max(0, d.location.x / max(1, g.size.width))) }
                    }.onEnded { _ in
                        // held is let go when the song changes under the hand
                        if let h = place.held { lib.player.seek(h * place.length) }
                        place.held = nil
                    })
        }
        .onDisappear { place.held = nil }
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue(clock(Int(place.shown)))
        .accessibilityAdjustableAction { lib.player.seek(place.seconds + ($0 == .increment ? 10 : -10)) }
    }
}
struct Line: View {
    var part: Double, height: CGFloat, rest: AnyShapeStyle, done: AnyShapeStyle
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(rest)
                Capsule().fill(done).frame(width: part > 0 ? max(height, g.size.width * part) : 0)
            }.frame(height: height).frame(maxHeight: .infinity)
        }
    }
}
struct Keys: View {
    private var lib: Library { .shared }
    var side: CGFloat, big: CGFloat, gap: CGFloat
    var body: some View {
        let p = lib.player
        HStack(spacing: gap) {
            key("backward.fill", side, "Previous") { p.previous() }.disabled(p.current == nil)
            ZStack {
                key(p.playing ? "pause.fill" : "play.fill", big, p.playing ? "Pause" : "Play") { lib.playOrPause() }
                    .opacity(p.loading ? 0.25 : 1)
                if p.loading { ProgressView().controlSize(.small).allowsHitTesting(false) }
            }.disabled(p.current == nil && lib.shown.isEmpty)
            key("forward.fill", side, "Next") { p.next() }.disabled(p.current == nil)
        }
    }
    private func key(_ s: String, _ size: CGFloat, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: s).font(.system(size: size, weight: .medium)).frame(
                width: size * 1.4 + 10, height: size * 1.4 + 6
            ).contentShape(.rect)
        }.buttonStyle(.plain).hand().help(name).accessibilityLabel(name)
    }
}
struct ShuffleKey: View {
    private var lib: Library { .shared }
    @Environment(\.tight) private var tight
    var size: CGFloat, on: AnyShapeStyle, off: AnyShapeStyle
    var body: some View {
        let p = lib.player
        Button {
            p.setShuffle(!p.shuffle)
        } label: {
            Image(systemName: "shuffle").font(.system(size: size, weight: .medium)).frame(
                width: size + (tight ? 9 : 16), height: size + 26
            ).contentShape(.rect)
        }
        .buttonStyle(.plain).hand().foregroundStyle(p.deals ? on : off).disabled(p.source?.isCast == true).help(
            "Shuffle"
        ).accessibilityLabel("Shuffle")
        .accessibilityAddTraits(p.shuffle ? .isSelected : [])
    }
}

/// The sign of an explicit song after its name, as in Apple Music.
struct Explicit: View {
    var t: Track, size: CGFloat, ink = AnyShapeStyle(.secondary)
    var body: some View {
        if t.explicit == true {
            Image(systemName: "e.square.fill").font(.system(size: size)).foregroundStyle(ink).help("Explicit")
                .accessibilityLabel("Explicit")
        }
    }
}
/// The player's row in a narrow window: its keys stand closer.
extension EnvironmentValues { @Entry var tight = false }
/// One key of the player's row: lit while it is on.
struct Key: View {
    @Environment(\.tight) private var tight
    var icon: String, name: String, size: CGFloat, on: Bool, lit: AnyShapeStyle, dim: AnyShapeStyle, act: () -> Void
    var body: some View {
        Button(action: act) {
            Image(systemName: icon).turns(icon).font(.system(size: size, weight: .medium)).frame(
                width: size + (tight ? 9 : 16), height: size + 26
            ).contentShape(.rect)
        }
        .buttonStyle(.plain).hand().foregroundStyle(on ? lit : dim).help(name).accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct LikeKeys: View {
    private var lib: Library { .shared }
    var size: CGFloat, on: AnyShapeStyle, off: AnyShapeStyle
    var both = true  // in a narrow window Dislike is only in the menus: the line of the song needs its place
    var body: some View {
        if let t = lib.player.current, lib.active != nil {
            let l = lib.liking(t)
            HStack(spacing: 0) {
                Key(
                    icon: l == .like ? "hand.thumbsup.fill" : "hand.thumbsup",
                    name: l == .like ? "Remove Like" : "Like", size: size, on: l == .like, lit: on, dim: off
                ) { lib.rate(t, .like) }
                if both || l == .dislike {
                    Key(
                        icon: l == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                        name: l == .dislike ? "Remove Dislike" : "Dislike", size: size, on: l == .dislike, lit: on,
                        dim: off
                    ) { lib.rate(t, .dislike) }
                }
            }
        }
    }
}
/// Off, the whole list again, this song again: a press goes round, as in Apple Music.
struct AgainKey: View {
    private var lib: Library { .shared }
    var size: CGFloat, on: AnyShapeStyle, off: AnyShapeStyle
    var body: some View {
        let a = lib.player.again
        Key(
            icon: a == .one ? "repeat.1" : "repeat",
            name: a == .off ? "Repeat" : a == .all ? "Repeat All" : "Repeat One", size: size, on: a != .off, lit: on,
            dim: off
        ) { lib.player.setAgain(a == .off ? .all : a == .all ? .one : .off) }
    }
}
/// Opens and closes what stands at the side. A song without words has no such key; its place stays empty, so that the
/// others do not move.
struct SideKey: View {
    private var lib: Library { .shared }
    var side: Side, size: CGFloat, on: AnyShapeStyle, off: AnyShapeStyle
    var body: some View {
        let open = lib.side == side
        let there = side == .queue || open || lib.sung.lyrics != nil || lib.sung.failed
        Key(
            icon: side == .queue ? "list.bullet" : "quote.bubble", name: side == .queue ? "Playing Next" : "Lyrics",
            size: size, on: open, lit: on, dim: off
        ) { withAnimation(Motion.move) { lib.side = open ? nil : side } }
        .opacity(there ? 1 : 0).disabled(!there)
    }
}

/// There only while the sleep timer runs: when it stops the music, and the way to put it off.
struct SleepKey: View {
    private var lib: Library { .shared }
    @Environment(\.tight) private var tight
    var size: CGFloat, on: AnyShapeStyle
    var body: some View {
        let p = lib.player
        if let s = p.sleep {
            Menu {
                ForEach(Player.Sleep.all, id: \.0) { n, t in
                    Toggle(t, isOn: Binding(get: { n == s.minutes }, set: { _ in p.fallAsleep(.init(minutes: n)) }))
                }
            } label: {
                Image(systemName: "moon.zzz.fill").font(.system(size: size, weight: .medium)).frame(
                    width: size + (tight ? 9 : 16), height: size + 26
                ).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().hand().foregroundStyle(on).help(
                s.name
            ).accessibilityLabel("Sleep Timer").accessibilityValue(s.name).transition(.opacity)
        }
    }
}

/// The speed, there only while an episode of a podcast is on.
struct PaceKey: View {
    private var lib: Library { .shared }
    var size: CGFloat, on = AnyShapeStyle(.tint), off = AnyShapeStyle(.secondary)
    var body: some View {
        let p = lib.player
        if p.current?.episode != nil {
            Menu {
                ForEach(Player.paces, id: \.self) { v in
                    Toggle(Player.name(v), isOn: Binding(get: { p.pace == v }, set: { _ in p.setPace(v) }))
                }
            } label: {
                Text(Player.name(p.pace)).font(.system(size: size, weight: .semibold).monospacedDigit()).frame(
                    height: size + 26
                ).padding(.horizontal, 6).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().hand().foregroundStyle(
                p.pace == 1 ? off : on
            ).help("Speed").accessibilityLabel("Speed").accessibilityValue(Player.name(p.pace))
        }
    }
}
struct VolumeKey: View {
    var size: CGFloat, ink: AnyShapeStyle, dim: AnyShapeStyle
    var body: some View {
        let p = Library.shared.player
        Loudness(
            value: p.volume, muted: p.muted, size: size, ink: ink, dim: dim, mute: { p.muted.toggle() },
            loud: { p.loud($0) }, held: .constant(false))
    }
}

struct Bar: View {
    private var lib: Library { .shared }
    @State private var wide: CGFloat = 0
    private func c(_ x: CGFloat) -> CGFloat { x * fitting(wide, 760) }
    var body: some View {
        let tight = wide < 740
        // The row takes the width it is given and never asks for more: its own size is reckoned from it.
        Color.clear.frame(height: c(58)).overlay { row(tight) }.environment(\.tight, tight)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16).padding(.bottom, 14).onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                wide = $0
            }
    }
    private func row(_ tight: Bool) -> some View {
        let p = lib.player
        return HStack(spacing: tight ? 8 : 10) {
            HStack(spacing: 10) {
                if let t = p.current {
                    Cover(url: t.art, side: c(38))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: c(5)) {
                            Text(t.title).font(.system(size: c(13), weight: .semibold)).lineLimit(1)
                            Explicit(t: t, size: c(12))
                        }
                        Text(p.fault ?? t.artist).font(.system(size: c(12))).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minWidth: tight ? 110 : 150, idealWidth: tight ? 130 : 200, maxWidth: tight ? 170 : c(210))
            .contentShape(.rect).pointerStyle(p.current == nil ? nil : .link).help(p.fault ?? "")
            .onTapGesture { if p.current != nil { lib.whole = .song } }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .contextMenu {
                if let t = p.current {
                    SongMenu(songs: [t], list: [t], source: p.source ?? .search(""), inPlaylist: nil, playing: true)
                }
            }
            LikeKeys(size: c(14), on: AnyShapeStyle(.tint), off: AnyShapeStyle(.secondary), both: !tight).padding(
                .leading, -8)
            Keys(side: c(16), big: c(24), gap: tight ? 0 : c(6))
            Times(c: c(1))
            HStack(spacing: 0) {
                SleepKey(size: c(14), on: AnyShapeStyle(.tint))
                PaceKey(size: c(13))
                ShuffleKey(size: c(14), on: AnyShapeStyle(.tint), off: AnyShapeStyle(.secondary))
                AgainKey(size: c(14), on: AnyShapeStyle(.tint), off: AnyShapeStyle(.secondary))
                VolumeKey(size: c(1), ink: AnyShapeStyle(.tint), dim: AnyShapeStyle(.secondary))
                SideKey(side: .lyrics, size: c(14), on: AnyShapeStyle(.tint), off: AnyShapeStyle(.secondary))
                SideKey(side: .queue, size: c(14), on: AnyShapeStyle(.tint), off: AnyShapeStyle(.secondary))
            }
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: c(58))
        .animation(Motion.over, value: p.sleep == nil)
    }
}
struct Times: View {
    private var lib: Library { .shared }
    var c: CGFloat
    var body: some View {
        let t = lib.player.current
        let place = lib.player.place
        // Measured: «1:49:00» is 42 wide at 11 pt, «12:34:56» 49.
        let wide = ((t?.seconds ?? 0) >= 36000 ? 51 : (t?.seconds ?? 0) >= 3600 ? 44 : 40) * c
        HStack(spacing: 10) {
            Text(t == nil ? "" : clock(place.told(t))).frame(width: wide, alignment: .trailing)
            Scrub { part in
                Line(
                    part: t == nil ? 0 : part, height: 5 * c, rest: AnyShapeStyle(.primary.opacity(0.28)),
                    done: AnyShapeStyle(.tint))
            }.frame(height: 24 * c).disabled(t == nil)
            Text(t?.time ?? "").frame(width: wide, alignment: .leading)
        }.font(.system(size: 11 * c).monospacedDigit()).foregroundStyle(.secondary)
    }
}

/// Stands in the toolbar only while songs of the shown playlist are not on the disk: a press saves them all, a press on
/// the ring stops. The last one saved, a tick for a moment, and it goes.
struct Download: View {
    var p: Playlist
    static func stands(_ p: Playlist, _ ticked: String?) -> Bool {
        Shelf.shared.state(p.tracks) != .yes || ticked == p.id
    }
    var body: some View {
        let shelf = Shelf.shared
        let s = shelf.state(p.tracks)
        let n = KeepSign.name(s, done: "Downloaded")
        Button {
            switch s {
            case .no: shelf.want(shelf.missing(p.tracks))
            case .on: shelf.cancel(p.tracks)
            case .stopped: shelf.go()
            case .yes: break
            }
        } label: {
            KeepSign(state: s, still: true)
        }
        .accessibilityLabel(n).help(n)
    }
}

/// An album among what was found: like the artists above it, a small picture and the name.
private struct FoundDisc: View {
    private var lib: Library { .shared }
    var d: Disc
    var body: some View {
        Button {
            lib.open(.disc(d))
        } label: {
            HStack(spacing: 10) {
                Cover(url: d.art, side: z(48))
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.title).font(.system(size: z(13), weight: .semibold)).lineLimit(1)
                    Text(d.sub).font(.system(size: z(12))).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: z(190), alignment: .leading)
            }.contentShape(.rect)
        }.buttonStyle(.plain).hand().contextMenu { DiscMenu(d: d) }.onHover {
            lib.nav.point(.screen(.disc(d), d.title), $0)
        }
    }
}
struct Main: View {
    private var lib: Library { .shared }
    @FocusState private var searching: Bool
    @State private var ticked: String?  // the playlist just saved whole
    /// Only a press of its button shows or hides it; kept for the next launch.
    @State private var sidebar = settings.object(forKey: "sidebar") as? Bool ?? true
    @State private var room: CGFloat = 900
    private var listed: Playlist? { if case .playlist(let id) = lib.screen { lib.playlist(id) } else { nil } }
    var body: some View {
        @Bindable var lib = Library.shared
        NavigationSplitView(
            columnVisibility: .init(
                get: { lib.people.isEmpty || !sidebar ? .detailOnly : .all },
                set: {
                    if !lib.people.isEmpty {
                        sidebar = $0 != .detailOnly
                        settings.set(sidebar, forKey: "sidebar")
                    }
                })
        ) {
            List(
                selection: .init(
                    get: { lib.screen as Screen? },
                    set: {
                        if let s = $0, lib.whole == nil, s != lib.screen {
                            if case .playlist(let id) = s, id.hasPrefix("new-") { return }
                            lib.open(s)
                        }
                    })
            ) { Sidebar() }
            .contextMenu(forSelectionType: Screen.self) { ids in
                switch ids.first {
                case .playlist(let id)?: if let p = lib.playlist(id), !lib.isNew(p) { ListMenu(p: p) }
                case let s?:
                    Button("Open in New Tab", systemImage: "plus.square.on.square") { lib.aside(s, name: lib.title(s)) }
                    Renew()
                    if let k = lib.people.flatMap({ Spot.all(Person($0.id)) }).first(where: { $0.to == s })?.id {
                        Divider()
                        Hide(key: k)
                    }
                case nil: Button("New Playlist", systemImage: "plus") { lib.new() }
                }
            } primaryAction: { ids in
                if case .playlist(let id)? = ids.first {
                    lib.player.play(all: lib.songs(id), .playlist(id), shuffled: lib.player.shuffle)
                }
            }
            .onDeleteCommand {
                if lib.whole == nil, case .playlist(let id) = lib.screen, let p = lib.playlist(id), p.mine {
                    lib.doomed = p
                }
            }
            // At the foot of the sidebar, where Notes and Reminders have theirs.
            // a bar, not an inset: the rows going under it fade out, or its words lay over theirs
            .safeAreaBar(edge: .bottom, spacing: 0) {
                Button {
                    lib.new()
                } label: {
                    Label("New Playlist", systemImage: "plus.circle").frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).font(.system(size: y(13))).foregroundStyle(.secondary).padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationSplitViewColumnWidth(min: y(170), ideal: y(210), max: y(300))
        } detail: {
            HStack(spacing: 0) {
                ZStack {
                    // The playlists looked at stay under what is open, so that coming back finds each scrolled as it
                    // was.
                    if lib.nav.sized {
                        ForEach(lib.kept, id: \.self) { id in
                            let on = lib.screen == .playlist(id)
                            let all = lib.songs(id)
                            SongTable(
                                songs: on ? lib.sifted(all) : all, all: all, source: .playlist(id), kind: .playlist(id),
                                on: on
                            ).scrollEdgeEffectHidden(!on, for: .top).opacity(on ? 1 : 0).allowsHitTesting(on).disabled(
                                !on
                            ).accessibilityHidden(!on)
                        }
                    }
                    other
                }.frame(minWidth: 0, maxWidth: .infinity)  // what does not fit is cut, not the window made wider
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect).contextMenu {
                        if lib.screen != .nowhere { Renew() }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { Tabs() }
                if let side = lib.side, !lib.people.isEmpty {
                    Divider()
                    SideView(side: side, room: room).transition(.move(edge: .trailing))
                }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                room = $0
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !lib.people.isEmpty { Bar() } }
            // A name is about to be typed in the sidebar.
            .onChange(of: lib.naming) {
                if lib.naming != nil, !sidebar {
                    sidebar = true
                    settings.set(true, forKey: "sidebar")
                }
            }
            .navigationTitle(name).navigationSubtitle(lib.screen == .downloads ? Shelf.shared.weight : "")
            .toolbar {
                Ways()
                if let p = listed, Download.stands(p, ticked) { ToolbarItem { Download(p: p) } }
                if case .albums = lib.screen {
                    ToolbarItem {
                        Menu {
                            Picker("Sort By", selection: $lib.shelved) {
                                ForEach(Library.Shelved.allCases, id: \.self) { Text($0.rawValue) }
                            }.pickerStyle(.inline)
                        } label: {
                            Label("Sort", systemImage: "arrow.up.arrow.down")
                        }.menuIndicator(.hidden).help("Sort")
                    }
                }
                Plus()
            }
            // Saved to the last song for a look: the tick stands for a moment.
            .onChange(of: listed.map { [$0.id, Shelf.shared.state($0.tracks) == .yes ? "yes" : "no"] }) { was, now in
                if let was, let now, was[0] == now[0], was[1] == "no", now[1] == "yes" { ticked = now[0] }
            }
            .task(id: ticked) {
                if ticked != nil {
                    try? await Task.sleep(for: .seconds(Motion.tick))
                    if !Task.isCancelled { ticked = nil }
                }
            }
            .searchable(text: $lib.query, placement: .toolbar, prompt: Text(AppFolder.site)).searchFocused($searching)
            .searchScopes($lib.reach, activation: .onSearchPresentation) {
                Text(AppFolder.site).tag(Reach.all)
                if !lib.people.isEmpty { Text("Library").tag(Reach.library) }
                if let p = lib.place { Text(p).tag(Reach.here) }
            }
            .onSubmit(of: .search) {
                if lib.enter(lib.query) {
                    searching = false
                    return
                }
                switch lib.screen {
                case .search(let q), .library(let q): if lib.find(lib.screen).fault != nil { lib.ask(q) }
                default: break
                }
                searching = false
            }
            .onChange(of: lib.askSearch) { searching = true }
        }
    }
    private var name: String {
        switch lib.screen {
        case .playlist, .home, .albums, .artists, .podcasts, .downloads: lib.title(lib.screen)
        default: ""
        }
    }
    /// Above the songs found: the artists, the albums, the playlists.
    @ViewBuilder private func found(_ f: Find, _ q: String) -> some View {
        if let why = f.fault {
            HStack {
                Text(why).foregroundStyle(.secondary)
                Button("Try Again") { lib.ask(q) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12)
        }
        if !f.artists.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    // Three: the one meant is not always the first.
                    ForEach(f.artists.prefix(3), id: \.artist) { a in
                        Button {
                            lib.open(.artist(a.artist))
                        } label: {
                            HStack(spacing: 12) {
                                Round(url: a.art, side: z(52))
                                Text(a.artist.name).font(.system(size: z(15), weight: .semibold)).lineLimit(1)
                                    .fixedSize()
                            }.contentShape(.rect)
                        }.buttonStyle(.plain).hand().help("Go to Artist").contextMenu {
                            PlaceMenu(to: .artist(a.artist), name: a.artist.name)
                        }.onHover { lib.nav.point(.screen(.artist(a.artist), a.artist.name), $0) }
                    }
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }.scrollIndicators(.never).fixedSize(horizontal: false, vertical: true)
        }
        if !f.discs.isEmpty {
            // The albums in one line, as many as the eye takes in; more of them by a scroll.
            ScrollView(.horizontal) {
                LazyHStack(spacing: 24) { ForEach(f.discs) { FoundDisc(d: $0) } }.padding(.horizontal, 20)
            }.frame(height: z(52) + 14)
        }
        // Playlists of other people, under the albums in the same way.
        if !f.lists.isEmpty {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 24) { ForEach(f.lists) { FoundDisc(d: $0) } }.padding(.horizontal, 20)
            }.frame(height: z(52) + 14)
        }
    }
    @ViewBuilder private var other: some View {
        switch lib.screen {
        case .search(let q), .library(let q):
            let f = lib.find(lib.screen)
            if f.songs.isEmpty, f.artists.isEmpty, f.discs.isEmpty, f.lists.isEmpty {
                if let why = f.fault {
                    Broken(why: why, aged: Fault.isAged(why)) { lib.ask(q) }
                } else if f.searching {
                    Wait()
                } else {
                    Blank(icon: "magnifyingglass", name: "Nothing Found")
                }
            } else {
                // What is found above the songs keeps its place; in a window too low for it and three songs all of it
                // goes up together, or it pushed the toolbar out of the window.
                let songs = lib.songs(found: lib.screen)
                let high =
                    (f.artists.isEmpty ? 0 : z(52) + 24) + (f.discs.isEmpty ? 0 : z(52) + 14)
                    + (f.lists.isEmpty ? 0 : z(52) + 14)
                GeometryReader { g in
                    if g.size.height < high + SongTable.heading + 3 * SongTable.row {
                        Scrolled(songs: songs, all: songs, source: .search(q), kind: .search) { found(f, q) }
                    } else {
                        VStack(spacing: 0) {
                            found(f, q)
                            if !songs.isEmpty {
                                SongTable(songs: songs, source: .search(q), kind: .search)
                            } else {
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }.id(lib.leaf.id)
            }
        case .artist(let a):
            let s = lib.sheet(a)
            if let p = s.page {
                ArtistView(artist: a, page: p, source: .artist(a.id ?? a.name)).id(p.artist.id)
            } else if let why = s.fault {
                Broken(why: why, aged: Fault.isAged(why)) { lib.refresh(asked: true) }
            } else {
                Wait()
            }
        case .playlist:
            if let p = listed, p.tracks.isEmpty, lib.offered(p.id).isEmpty, lib.under(p.id).lists.isEmpty {
                if let who = p.who, lib.filling.contains(who) {
                    if let why = lib.fault {
                        Broken(why: why, aged: Fault.isAged(why)) { lib.refresh(asked: true) }
                    } else {
                        Wait()
                    }
                } else {
                    Blank(icon: "music.note.list", name: "No Songs")
                }
            }
        case .disc(let d):
            let s = lib.sleeve(d)
            if let p = s.page {
                DiscView(disc: d, page: p, sleeve: s).id(d.id)
            } else if let why = s.fault {
                Broken(why: why, aged: Fault.isAged(why)) { lib.refresh(asked: true) }
            } else {
                Wait()
            }
        case .home(let p): HomeView(p: p).id(p)
        case .downloads:
            if lib.files.isEmpty {
                Blank(icon: "arrow.down.circle", name: "No Downloads")
            } else {
                SongTable(songs: lib.shown, all: lib.files, source: .files, kind: .files)
            }
        case .albums(let p):
            CoverPage(
                tiles: lib.albums(p).filter { lib.sifted($0.title + " " + $0.sub) }.map(Tile.disc), icon: "square.stack"
            ).id(lib.screen)
        case .podcasts(let p):
            CoverPage(
                tiles: (lib.has[p]?.casts ?? []).filter { lib.sifted($0.title + " " + $0.sub) }.map(Tile.disc),
                icon: "dot.radiowaves.left.and.right"
            ).id(lib.screen)
        case .artists(let p):
            CoverPage(
                tiles: (lib.has[p]?.stars ?? []).filter { lib.sifted($0.artist.name) }.map(Tile.star),
                icon: "music.microphone"
            ).id(lib.screen)
        case .nowhere:
            if lib.people.isEmpty {
                Welcome()
            } else if let why = lib.fault {
                Broken(why: why, aged: Fault.isAged(why)) { lib.refresh(asked: true) }
            } else if lib.playlists.isEmpty {
                Wait()
            } else {
                Color.clear
            }
        }
    }
}
