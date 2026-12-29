import SwiftUI

extension Library {
    // MARK: going about

    /// A playlist of the library is that one, by whatever way it is come to.
    func proper(_ s: Screen) -> Screen {
        guard case .disc(let d) = s, !d.isAlbum, !d.isShow, case let id = d.bare,
            let p = playlist(id)
                ?? active.flatMap({ playlist(id == "LM" ? Playlist.liked($0) : Playlist.kept(id, $0)) })
        else { return s }
        return .playlist(p.id)
    }
    func open(_ s: Screen) {
        let s = proper(s)
        whole = nil
        called += 1
        if s == screen {
            if case .artist(let a) = s, sheet(a).fault != nil || sheet(a).short != nil { load(a) }
            return
        }
        nav.go(s)
    }
    /// The front tab shows this one from now on.
    func shown(_ s: Screen) {
        looking = nil
        whole = nil
        hush = true
        sift = []
        reach = .all  // hush: what the field looks through is set back without looking
        switch s {
        case .playlist(let id):
            if let p = playlist(id)?.who { hand(to: p) }
            kept.removeAll { $0 == id }
            kept.append(id)
            if kept.count > 6 { kept.removeFirst() }
            quiet("")
            remember()
            learn()
            if let p = playlist(id) { suggest(p) }
        case .artist(let a):
            player.journal.note("artist", ["artist": a.name, "id": a.id])
            quiet("")
            if sheets[a.id ?? a.name].map({ $0.short != nil || $0.fault != nil }) ?? true { load(a) }
        case .search(let q), .library(let q):
            if case .library = s { reach = .library }
            quiet(q)
            if finds[s].map({ $0.fault != nil }) ?? true { ask(q) }
        case .disc(let d):
            quiet("")
            if sleeves[d].map({ $0.short != nil || $0.fault != nil }) ?? true { load(d) }
        case .home(let p):
            hand(to: p)
            quiet("")
            front(p, anew: false)
        case .albums(let p), .artists(let p), .podcasts(let p):
            hand(to: p)
            quiet("")
        case .nowhere: quiet("")
        case .downloads:
            quiet("")
            know()
        }
        // What no tab leads to any more is let go.
        let on = Set(leaves.flatMap { [$0.screen] + $0.back + $0.ahead })
        finds = finds.filter { on.contains($0.key) }
        sleeves = sleeves.filter { d, _ in on.contains(.disc(d)) || player.source == .disc(d.id) }
        marks = marks.filter { on.contains($0.key) }
        unders = unders.filter { k, _ in
            on.contains(.playlist(k)) || kept.contains(k) || on.contains(.disc(Disc(id: k, title: "")))
        }
    }
    func selected(_ t: Leaf, first: Bool) { shown(t.screen) }
    func closed(_ t: Leaf) {}
    func title(_ s: Screen) -> String {
        switch s {
        case .playlist(let id): playlist(id)?.title ?? ""
        case .search(let q), .library(let q): q
        case .artist(let a): a.name.isEmpty ? sheets[a.id ?? ""]?.page?.artist.name ?? "" : a.name
        case .disc(let d): d.title.isEmpty ? sleeves[d]?.page?.disc.title ?? "" : d.title
        case .downloads: "Downloads"
        case .home: "Home"
        case .albums: "Albums"
        case .artists: "Artists"
        case .podcasts: "Podcasts"
        case .nowhere: ""
        }
    }
    func name(_ t: Leaf) -> String {
        if t.screen == .nowhere, !people.isEmpty { return "New Tab" }
        return title(t.screen).isEmpty ? t.name : title(t.screen)
    }
    func sounds(_ t: Leaf) -> Bool { player.playing && player.source != nil && player.source == source(t.screen) }
    func quiet(_ q: String) {
        hush = true
        query = q
        hush = false
    }  // the field follows the screen, not the other way round
    /// Esc in the field: the words are taken back, and the screen from before them comes back.
    func unask() {
        query = ""
        reach = .all
    }
    /// Home, unless it is taken out of the sidebar: then an empty sheet.
    var fresh: Screen { active.flatMap { hidden.contains($0.id + " home") ? nil : .home($0) } ?? .nowhere }
    func typed(_ s: Screen) -> String {
        switch s {
        case .search(let q), .library(let q): q
        default: ""
        }
    }
    /// Everywhere, wherever the field was looking before.
    func search(_ words: String) {
        if enter(words) { return }
        hush = true
        reach = .all
        sift = []
        query = words
        hush = false
        typed = words.count
        lookUp()
    }
    /// What is shown, named for the field that can look through it; nil: there is nothing to sift.
    var place: String? {
        switch screen {
        case .playlist, .albums, .artists, .podcasts, .disc, .downloads: title(screen)
        default: nil
        }
    }

    // MARK: links

    enum Link {
        case song(String)
        case at(Screen)
    }
    /// What an address of YouTube Music leads to; nil: it is none, or of a kind not shown here.
    static func meant(_ u: URL) -> Link? {
        guard u.host()?.lowercased() == "music.youtube.com",
            let c = URLComponents(url: u, resolvingAgainstBaseURL: false)
        else { return nil }
        let part = u.pathComponents.dropFirst()
        let end = part.dropFirst().first ?? ""
        func value(_ n: String) -> String? {
            c.queryItems?.first { $0.name == n }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        func page(_ id: String) -> Screen? {
            id.hasPrefix("UC")
                ? .artist(Artist(name: "", id: id))
                : ["MPRE", "MPSP", "VL"].contains(where: id.hasPrefix) ? .disc(Disc(id: id, title: "")) : nil
        }
        switch part.first ?? "" {
        case "watch": return value("v").flatMap { $0.wholeMatch(of: /[A-Za-z0-9_-]{11}/) == nil ? nil : .song($0) }
        case "playlist": return value("list").map { .at(.disc(Disc(id: "VL" + $0, title: ""))) }
        case "channel", "browse": return page(end).map(Link.at)
        case "search": return value("q").map { .at(.search($0)) }
        default: return nil
        }
    }
    /// What stands in the field is a link: it is opened, and the field is empty again.
    @discardableResult func enter(_ s: String) -> Bool {
        let q = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.contains(" "), q.contains("music.youtube.com/"),
            let u = URL(string: q.hasPrefix("http") ? q : "https://" + q), Self.meant(u) != nil
        else { return false }
        quiet("")
        typed = 0
        arrive(u, own: false)
        return true
    }
    /// `own`: in a tab of its own, as whatever comes from another app. A song has no page: its album is opened with the
    /// song marked in it, and nothing begins to play by itself; one that is on no album plays, for there is nothing to
    /// show.
    @discardableResult func arrive(_ u: URL, own: Bool) -> Bool {
        guard let l = Self.meant(u) else { return false }
        func go(_ s: Screen) {
            let s = proper(s)
            if own {
                whole = nil
                select(nav.aside(s, name: title(s)))
            } else {
                open(s)
            }
        }
        switch l {
        case .at(let s): go(s)
        case .song(let v):
            Task {
                do {
                    let t = try await YouTube.shared.song(v)
                    guard t.episode == nil, let id = t.albumID else {
                        player.play(t, from: [t], .search(""))
                        return
                    }
                    let d = Disc(id: id, title: t.album ?? "", art: t.art)
                    go(.disc(d))
                    await sleeves[d]?.work?.value
                    if screen == .disc(d),
                        let x = songs(d).first(where: { $0.video == v })
                            ?? songs(d).first(where: { $0.title == t.title })
                    {
                        picked = [x.id]
                    }
                } catch { tell(error.localizedDescription) }
            }
        }
        return true
    }

    func address(_ s: Screen) -> String? {
        switch s {
        case .playlist(let id) where id.hasPrefix("MLPT-"): "https://music.youtube.com/library/uploaded_songs"
        case .playlist(let id): "https://music.youtube.com/playlist?list=\(Playlist.real(id))"
        case .artist(let a): a.id.map { "https://music.youtube.com/channel/\($0)" }
        case .disc(let d):
            d.isAlbum
                ? "https://music.youtube.com/\(d.list.map { "playlist?list=\($0)" } ?? "browse/\(d.id)")"
                : "https://music.youtube.com/playlist?list=\(d.bare)"
        case .home: "https://music.youtube.com"
        case .albums: "https://music.youtube.com/library/albums"
        case .artists: "https://music.youtube.com/library/artists"
        case .podcasts: "https://music.youtube.com/library/podcasts"
        case .search(let q), .library(let q):
            URL(string: "https://music.youtube.com/search")?.appending(queryItems: [URLQueryItem(name: "q", value: q)])
                .absoluteString
        case .nowhere, .downloads: nil
        }
    }
    func address(_ u: URL) -> String { u.absoluteString }
    func follow(_ u: URL, aside: Bool) {
        if Self.meant(u) != nil {
            arrive(u, own: aside)
        } else if ["http", "https", "mailto"].contains(u.scheme?.lowercased()) {
            NSWorkspace.shared.open(u)
        }
    }
    func leads(_ u: URL) -> Bool { Self.meant(u) != nil }

    func copy(_ songs: [Track]) { put(songs.map { "https://music.youtube.com/watch?v=\($0.video)" }) }
    func put(_ s: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.joined(separator: "\n"), forType: .string)
    }
    // MARK: the whole screen, the keys

    var isWhole: Bool { whole != nil }
    var canWhole: Bool { player.current != nil }
    func toggleWhole() { whole = whole == nil ? .song : nil }
    func leaveWhole() { leave() }
    func endWhole() { whole = nil }
    var canPickAll: Bool { whole == nil && !away && !shown.isEmpty }
    func pickAll() { picked = Set(shown.map(\.id)) }
    var canRemovePicked: Bool {
        if away {
            false
        } else if screen == .downloads || uploaded != nil {
            whole == nil && !picked.isEmpty
        } else if case .playlist(let id) = screen {
            whole == nil && !picked.isEmpty && playlist(id)?.takes == true
                && !picked.isSubset(of: under(id).songs.map(\.id))
        } else {
            false
        }
    }
    /// One's own uploads, if they are what is shown.
    private var uploaded: String? {
        if case .playlist(let id) = screen, playlist(id)?.isUploads == true { id } else { nil }
    }
    /// Of what is seen: a song marked and then hidden by the words in the field stays.
    func removePicked() {
        if screen == .downloads, canRemovePicked {
            let l = Set(shown.filter { picked.contains($0.id) }.map(\.video))
            picked = []
            Shelf.shared.remove(l, undo)
            return
        }
        if uploaded != nil, canRemovePicked {
            unloading = shown.filter { picked.contains($0.id) }
            return
        }
        if case .playlist(let id) = screen, canRemovePicked { remove(picked.intersection(shown.map(\.id)), from: id) }
    }
    func know() { Shelf.shared.know { playlists.flatMap(\.tracks) + laidPages.flatMap(\.songs) } }

    /// After a trouble: the list, the song that stood still and the downloads go on.
    func again() {
        player.forgive()
        refresh(asked: true)
        if player.current != nil, player.fault != nil { player.toggle() }
        Shelf.shared.go()
    }
    func playOrPause() {
        if player.current != nil {
            player.toggle()
        } else if let source, let t = shown.first(where: { picked.contains($0.id) }) {
            player.play(t, from: shown, source)
        } else if case .playlist(let id) = screen, let t = offered(id).first(where: { picked.contains($0.id) }) {
            player.play(t, from: [t], .offered(id))
        } else if let source {
            player.play(all: shown, source, shuffled: player.shuffle)
        }
    }
}
