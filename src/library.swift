import SwiftUI
import Observation

/// nowhere: there is no playlist. `library`: words looked for in what the account has saved, not in all of YouTube
/// Music.
enum Screen: Codable, Hashable {
    case nowhere
    case playlist(String)
    case search(String)
    case artist(Artist)
    case library(String)
    case disc(Disc)
    case home(Person)
    case albums(Person)
    case artists(Person)
    case downloads
}
/// Where the search field looks: everywhere, in the account's library, in what is shown.
enum Reach: Hashable { case all, library, here }
enum Whole: Hashable {
    case playlist(String)
    case song
}  // what is open on the whole screen

/// A column's heading sorts by it: up, down, and nothing else.
enum Column: String, Codable, CaseIterable { case title, artist, playlist, released, plays, time }
struct Sort: Codable, Hashable {
    var by: Column
    var up: Bool
}

/// A tab keeps nothing of its own here: the music is one for all of them.
@MainActor final class Own {
    struct Kept {}
    var kept: Kept? {
        get { nil }
        set {}
    }
}
/// What was found for some words; kept while a tab leads to it, so that coming back finds it as it was.
@MainActor @Observable final class Find {
    fileprivate(set) var artists: [ArtistPage] = []
    fileprivate(set) var discs: [Disc] = []
    fileprivate(set) var lists: [Disc] = []  // playlists of other people
    fileprivate(set) var songs: [Track] = []
    fileprivate(set) var fault: String?
    fileprivate(set) var searching = false
    @ObservationIgnored fileprivate var work: Task<Void, Never>?
}
/// An artist's page as it comes in.
@MainActor @Observable final class Sheet {
    fileprivate(set) var page: ArtistPage?
    fileprivate(set) var fault: String?
    fileprivate(set) var opened = false  // it has all its songs, or no more will come
    fileprivate(set) var short: String?  // why some of them are missing
    enum Tab: String, CaseIterable {
        case songs = "Songs"
        case albums = "Albums"
        case singles = "Singles & EPs"
    }
    var tab = Tab.songs
    @ObservationIgnored fileprivate var work: Task<Void, Never>?
}

/// An album's page, or that of a playlist of somebody else's, as it comes in.
@MainActor @Observable final class Sleeve {
    fileprivate(set) var page: DiscPage?
    fileprivate(set) var fault: String?
    fileprivate(set) var opened = false
    fileprivate(set) var short: String?
    @ObservationIgnored fileprivate var work: Task<Void, Never>?
}
/// What an account has besides its playlists. Kept on the disk, so that its pages are there at once.
// records: YouTube's watch history is on
struct Has: Codable, Equatable { var albums: [Disc] = [], stars: [Star] = [], records = false }

/// The playlists of every account, what the window shows, and the changes that are made.
@MainActor @Observable final class Library {
    private(set) var playlists: [Playlist] = [] { didSet { index() } }
    /// The accounts in the order of the sidebar; one Google has signed out stands there until it is signed in anew or
    /// taken away.
    private(set) var people = Person.cards
    private(set) var signed = Set(Person.all.filter { Session.read($0) != nil })
    private(set) var active: Person? {
        didSet {
            UserDefaults.standard.set(active?.id, forKey: "active")
            if active != oldValue { index() }
        }
    }  // whose name everything is done in: whose list was opened last
    private(set) var has: [Person: Has] = [:]
    var hidden = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? []) {
        didSet { UserDefaults.standard.set(hidden.sorted(), forKey: "hidden") }
    }  // rows taken out of the sidebar
    var leaving: Person?  // asked whether to sign it out
    private(set) var fault: String?  // why the playlists could not be brought up to date
    var notice: String?  // a change YouTube did not take
    let nav: Nav
    private(set) var kept: [String] = []  // the playlists looked at: their lists stay where they were scrolled to
    // the picked songs, each screen's own: they are there again on coming back
    private var marks: [Screen: Set<String>] = [:]
    var picked: Set<String> {
        get { marks[screen] ?? [] }
        set { marks[screen] = newValue.isEmpty ? nil : newValue }
    }
    func picked(_ s: Screen) -> Set<String> { marks[s] ?? [] }
    private(set) var called = 0  // counts up: a page was asked for, the one that is there too
    var naming: String?  // the playlist whose name is being typed in the sidebar; «» is one not made yet
    var doomed: Playlist?  // asked whether to delete it
    // by the playlist's id; «artist» for the pages of artists; «search» lives as long as the words
    private(set) var sorts: [String: Sort] = [:]
    var whole: Whole? {
        didSet {
            if whole == nil { under = nil } else if whole == .song, case .playlist? = oldValue { under = oldValue }
        }
    }
    @ObservationIgnored private var under: Whole?  // the playlist on the whole screen from which the song was opened
    func leave() {
        let u = whole == .song ? under : nil
        under = nil
        whole = u
    }
    var reveal: String?  // a song to scroll to
    var looking: Looking?  // a picture over the window
    // counts up: the search field takes the keyboard
    var askSearch = 0 { didSet { if query.isEmpty { reach = .all } } }

    var query = "" { didSet { if query != oldValue { look() } } }
    private var finds: [Screen: Find] = [:]
    private var sheets: [String: Sheet] = [:]
    func find(_ s: Screen) -> Find { finds[s] ?? Find() }
    func sheet(_ a: Artist) -> Sheet { sheets[a.id ?? a.name] ?? Sheet() }
    // a song, by its name and by its video -> the playlists it stands in
    private(set) var homes: [String: [String]] = [:]
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var edits: Task<Void, Never>?  // one change after another, in the order made
    @ObservationIgnored private var wanted: Bool?  // asked for while one goes on; true: by a press
    // accounts just signed in: their playlists stand there, their songs are on the way
    private(set) var filling: Set<Person> = []
    // changes not yet at YouTube, each by what it will be called if it fails
    @ObservationIgnored private var pending: [Int: String] = [:]
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var cut: Fault?
    @ObservationIgnored private var lost: [String] = []  // those that failed in this row of changes
    @ObservationIgnored var closing = false  // the window is gone: what failed is told by the one who closes
    // the playlists as YouTube is known to have them: what is kept on the disk, and what a failure goes back to
    @ObservationIgnored private var sure: [Playlist] = []
    @ObservationIgnored private var told: Set<String> = []
    @ObservationIgnored private var changed = Date.distantPast
    @ObservationIgnored private var added: Set<String> = []  // places of songs added and not yet saved to the library
    @ObservationIgnored private var order: [String] = []  // one's own order of the playlists
    // our stand-in id of a new place -> the one YouTube gave it
    @ObservationIgnored private var real: [String: String] = [:]
    @ObservationIgnored private(set) var refreshed = Date.distantPast
    @ObservationIgnored private var whole2 = Date.distantPast  // when the long lists were last read to their end
    fileprivate(set) var feeds: [Person: Front] = [:]
    fileprivate var sleeves: [Disc: Sleeve] = [:]
    /// Likes and dislikes known of songs, by account and song; what Liked Music holds is known without it.
    private(set) var ratings: [String: Liking] = [:]
    let sung = Sung()
    private var likedNow: Set<String> = []
    enum Shelved: String, CaseIterable {
        case title = "Title"
        case artist = "Artist"
        case newest = "Newest"
        case oldest = "Oldest"
    }
    var shelved = UserDefaults.standard.string(forKey: "albums").flatMap(Shelved.init) ?? .title {
        didSet { UserDefaults.standard.set(shelved.rawValue, forKey: "albums") }
    }
    var side: Side? = UserDefaults.standard.string(forKey: "side").flatMap(Side.init) {
        didSet { UserDefaults.standard.set(side?.rawValue, forKey: "side") }
    }  // what stands beside the list: the queue or the words
    var reach = Reach.all {
        didSet {
            if reach != oldValue {
                if oldValue == .here { sift = [] }
                look()
            }
        }
    }
    /// The words by which what is shown is sifted.
    private(set) var sift: [String] = []
    @ObservationIgnored private let facts = Facts()
    /// One for the whole app. Not through SwiftUI's environment: it does not reach the cells of a Table (a crash in
    /// search, 2026-12-25).
    static let shared = Library(Player())
    static var first: Library { shared }  // the shared part's name for it: here there is one window
    let undo = UndoManager()
    let player: Player

    nonisolated static let test = AppFolder.test, folder = AppFolder.url
    private let file = folder.appending(path: "library.json"), stateFile = folder.appending(path: "state.json"),
        hasFile = folder.appending(path: "sections.json")

    /// What the app comes back to at its next launch.
    private struct State: Codable {
        var sorts: [String: Sort] = [:]
        var order: [String] = []
        var added: Set<String> = []
        var song: Track?
        var list: String?
        var seconds = 0.0
        var shuffle = false
        var rounds: Rounds?
        var again: String?
        var queue: [Track]?
        var from: Source?
        var songs: [Track]?
    }  // a new field is optional: without it an older file would not be read at all

    init(_ p: Player) {
        player = p
        nav = Nav(.nowhere)
        nav.lib = self
        let s =
            (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        sorts = s.sorts
        order = s.order
        added = s.added
        // The last known playlists are there at once; the fresh ones come in behind them.
        if let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode([Playlist].self, from: d) {
            sure = l.map {
                var p = $0
                p.who = p.who ?? Person.all.first
                return p
            }.filter { p in Person.all.contains { $0 == p.who } }
            playlists = dressed(sure)
            index()
        }
        if let d = try? Data(contentsOf: hasFile), let h = try? JSONDecoder().decode([String: Has].self, from: d) {
            has = Dictionary(uniqueKeysWithValues: h.map { (Person($0.key), $0.value) })
        }
        active =
            UserDefaults.standard.string(forKey: "active").flatMap { i in Person.all.first { $0.id == i } }
            ?? Person.all.first
        index()
        nav.begin(fresh)
        player.start(s.shuffle, s.again.flatMap(Again.init) ?? .off)
        player.rounds = s.rounds ?? Rounds()
        if let t = s.song, let id = s.list, let mine = playlist(id)?.tracks.first(where: { $0.id == t.id }) {
            player.restore(mine, songs(id), .playlist(id), at: s.seconds, queue: s.queue ?? [])
        } else if let t = s.song, let from = s.from, let l = s.songs, l.contains(where: { $0.id == t.id }) {
            player.restore(t, l, from, at: s.seconds, queue: s.queue ?? [])
        }
        player.changed = { [weak self] in self?.remember() }
        player.journal.full = { [weak self] in self?.whole != nil }
        player.journal.named = { [weak self] s in
            switch s {
            case .playlist(let id): .init(kind: "playlist", id: id, title: self?.playlist(id)?.title)
            case .artist(let a): .init(kind: "artist", id: a, title: self?.sheets[a]?.page?.artist.name)
            case .search(let q): .init(kind: "search", id: nil, title: q)
            case .disc(let id):
                .init(
                    kind: id.hasPrefix("MPRE") ? "album" : "playlist", id: id,
                    title: self?.sleeves.keys.first { $0.id == id }?.title)
            case .row(let r): .init(kind: "home", id: nil, title: r)
            case .files: .init(kind: "downloads")
            }
        }
        player.whose = { [weak self] in self?.active }
        player.turned = { [weak self] in self?.turned($0) }
        if player.current != nil { turned(player.current) }
        player.heard = { [weak self] in self?.report($0, $1, $2) }
        speak()
        Shelf.shared.trouble = { [weak self] f, t in self?.player.trouble = Trouble(f, t) }
        Shelf.shared.told = { [weak self] in self?.tell($0) }
        if case .home(let p) = screen { front(p, anew: false) }
        know()
        refresh()
    }
    /// Two things to be told at once stand in one message: neither covers the other.
    private func tell(_ s: String) { notice = notice.map { $0 + "\n" + s } ?? s }
    func remember() {
        var s = State(
            sorts: sorts, order: order, added: added, shuffle: player.shuffle, rounds: player.rounds,
            again: player.again.rawValue)
        // a search and a page of an album forget theirs
        s.sorts = s.sorts.filter { k, _ in k == "artist" || k == "downloads" || playlist(k) != nil }
        if let from = player.source, let (t, at) = player.mark {
            s.song = t
            s.seconds = at
            s.queue = player.kept
            // An album's or an artist's songs are not in the library's own file: they go along, as many as are ever
            // heard of them.
            if case .playlist(let id) = from {
                s.list = id
            } else {
                s.from = from
                s.songs = Array(player.laidOut.prefix(500))
            }
        }
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: stateFile, options: .atomic) }
    }

    // MARK: reading

    /// `asked`: it was pressed, so what is open is read anew and a trouble already told is told again.
    func refresh(asked: Bool = false) {
        if asked {
            told = []
            switch screen {
            case .artist(let a): load(a)
            case .search(let q), .library(let q): ask(q)
            case .disc(let d): load(d)
            case .home(let p): front(p, anew: true)
            default: break
            }
        }
        guard pending.isEmpty, !signed.isEmpty else { return }
        if refreshing != nil {
            wanted = wanted == true || asked
            return
        }  // what goes on may have been asked before the change this one is for
        let start = Date.now
        let all = asked || whole2 < .now - 3600
        refreshing = Task {
            defer {
                refreshing = nil
                if let w = wanted {
                    wanted = nil
                    if !closing { refresh(asked: w) }
                }
            }
            var why: Error?
            var fresh: [Playlist] = []
            for p in people.map({ Person($0.id) }) {
                // One Google has signed out keeps what is known of it until it is signed in anew.
                guard signed.contains(p) else {
                    fresh += sure.filter { $0.who == p }
                    continue
                }
                do {
                    // For a few seconds after a change YouTube may still give the list as it was (seen 2026-12-25: a
                    // song taken out
                    // came back on the screen). So a list that disagrees soon after a change made here is asked for
                    // again before it is believed.
                    let old = sure.filter { $0.who == p }
                    var l = try await read(p, all)
                    for _ in 0..<3 where changed > .now - 20 && pending.isEmpty && places(l) != places(old) {
                        try await Task.sleep(for: .seconds(3))
                        l = try await read(p, all)
                    }
                    fresh += l
                } catch is CancellationError { return } catch {
                    why = why ?? error
                    fresh += sure.filter { $0.who == p }
                }  // one account's trouble does not empty another's lists
                if Task.isCancelled { return }
            }
            // Something was changed meanwhile, or it has just reached YouTube: what came is already old.
            guard pending.isEmpty else { return }
            if changed > start {
                wanted = wanted ?? false
                return
            }
            // An account just signed in whose lists did not all come: they stand there, and it is asked again.
            let part = playlists.filter { p in
                p.who.map { w in filling.contains(w) && !fresh.contains { $0.who == w } } == true
            }
            filling = Set(part.compactMap(\.who))
            // A song new in one's playlists, wherever it was added, is saved to the disk by itself; those there before
            // wait for the button.
            let had = Set(sure.map(\.id))
            let before = Set(sure.flatMap(\.tracks).map(\.video))
            let new = fresh.filter { $0.takes && had.contains($0.id) }.flatMap(\.tracks).filter {
                !before.contains($0.video)
            }
            if !new.isEmpty { Shelf.shared.want(new) }
            let old = places(playlists)
            sure = fresh
            keep()
            let d = dressed(fresh + part)
            if d != playlists {
                // Changed from elsewhere (a phone, the site): an undo made for the old list would hit the wrong places.
                if places(d) != old { undo.removeAllActions() }
                playlists = d
                followAll()
            }
            tidy()
            remember()
            learn()
            if let e = why {
                if fault != e.localizedDescription || asked {
                    fault = e.localizedDescription
                    if (e as? Fault)?.grave != true { Word.shared.say(e.localizedDescription) }
                }
                // The same trouble that will stop the sound: told at the start, not at the first song. Once, while it
                // lasts.
                if let f = e as? Fault, f.grave, told.insert(f.mark).inserted { tell(f) }
            } else {
                fault = nil
                told = []
                refreshed = .now
                if all { whole2 = .now }
            }
            if !Self.saves { added = [] }
            for l in fresh where l.mine {
                for t in l.tracks where added.contains(t.id) {
                    if let k = t.saveToken, let p = l.who {
                        do { try await YouTube.shared.save(k, p) } catch { continue }
                    }
                    added.remove(t.id)
                }
            }
            remember()
        }
    }
    /// A trouble with an account is told on the screen, and the account is no longer taken for one that is signed in.
    private func tell(_ f: Fault) {
        if case .signedOut(let p?) = f { signed.remove(p) }
        player.trouble = Trouble(f)
    }
    /// A playlist that is no more leaves every tab and every way back.
    private func tidy() {
        let there = Set(playlists.map(\.id))
        kept.removeAll { !there.contains($0) }
        let was = screen
        nav.change({ $0 == .nowhere ? fresh : stands($0) ? $0 : nil }, or: fresh)
        if screen != was { shown(screen) }
    }
    private func stands(_ s: Screen) -> Bool {
        switch s {
        case .playlist(let id): playlists.contains { $0.id == id }
        case .home(let p), .albums(let p), .artists(let p): people.contains { $0.id == p.id }
        default: true
        }
    }
    private func read(_ p: Person, _ all: Bool) async throws -> [Playlist] {
        let y = YouTube.shared
        let known = Dictionary(sure.filter { $0.who == p }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let start = Date.now
        async let albums = y.albums(p)
        async let stars = y.stars(p)
        async let records = y.records(p)
        var l = try await y.playlists(p)
        // The first time they are shown before their songs have come.
        if known.isEmpty, pending.isEmpty, !Task.isCancelled {
            filling.insert(p)
            playlists = dressed(playlists.filter { $0.who != p } + l)
            tidy()
        }
        try await withThrowingTaskGroup(of: (Int, [Track], String?, String?).self) { g in
            // Four at a time: a library of a hundred lists asked for at once is what gets an address shut out.
            var out = 0
            for (i, q) in l.enumerated() {
                if out >= 4, let (i, t, v, s) = try await g.next() {
                    l[i].tracks = t
                    l[i].privacy = v
                    l[i].size = s
                    out -= 1
                }
                out += 1
                g.addTask {
                    let seen = Seen()
                    let old = known[q.id]
                    do {
                        let t = try await y.tracks(
                            of: q.id, who: p, known: all ? [] : old?.tracks ?? [], size: old?.size,
                            head: { j in await seen.put(YouTube.privacy(j), YouTube.size(j)) })
                        return (i, t, await seen.privacy, await seen.size)
                    } catch let f as Fault where q.own == false && !q.isLiked {
                        // Somebody else's, deleted or closed since: it does not hold up the account's own.
                        switch f {
                        case .offline, .slow, .unwell: throw f
                        default: return (i, old?.tracks ?? [], nil, old?.size)
                        }
                    }
                }
            }
            for try await (i, t, v, s) in g {
                l[i].tracks = t
                l[i].privacy = v
                l[i].size = s
            }
        }
        // The rest of the library does not hold the playlists up: what of it did not come stays as it was.
        var h = has[p] ?? Has()
        if let a = try? await albums { h.albums = a }
        if let s = try? await stars { h.stars = s }
        if let r = try? await records { h.records = r }
        // So soon after a change YouTube may still tell the old ones.
        if pending.isEmpty, changed < start - 20, !Task.isCancelled, has[p] != h {
            has[p] = h
            keepHas()
        }
        return l
    }
    private actor Seen {
        var privacy: String?, size: String?
        func put(_ p: String?, _ s: String?) {
            privacy = p
            size = s
        }
    }
    private func keepHas() {
        if let d = try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: has.map { ($0.key.id, $0.value) })) {
            try? d.write(to: hasFile, options: .atomic)
        }
    }
    /// Liked Music by its songs alone: the number of a place there is YouTube's own business.
    private func places(_ l: [Playlist]) -> [[String]] {
        l.sorted { $0.id < $1.id }.map { p in [p.id] + p.tracks.map { p.isLiked ? $0.video : $0.id } }
    }
    private func keep() { if let d = try? JSONEncoder().encode(sure) { try? d.write(to: file, options: .atomic) } }
    /// In one's own order, a new one at the end, and with what is known of each song.
    private func dressed(_ l: [Playlist]) -> [Playlist] {
        let at = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return l.enumerated().sorted {
            (at[$0.element.id] ?? 1000 + $0.offset) < (at[$1.element.id] ?? 1000 + $1.offset)
        }.map {
            var p = $0.element
            p.tracks = facts.fill(p.tracks)
            return p
        }
    }
    private func learn() {
        // Of what is on the screen: a library of thousands is not asked about in one go.
        guard case .playlist(let id) = screen, let l = playlist(id), !l.tracks.isEmpty else { return }
        Genres.shared.want(l.tracks)
        facts.read(l.tracks) { [self] in
            if let i = playlists.firstIndex(where: { $0.id == id }), case let t = facts.fill(playlists[i].tracks),
                t != playlists[i].tracks
            {
                playlists[i].tracks = t
                player.follow(songs(id), .playlist(id))
            }
        }
    }
    /// Among those of one account, as the sidebar shows them.
    func movePlaylists(_ from: IndexSet, _ to: Int, of p: Person) {
        var l = rows(p)
        l.move(fromOffsets: from, toOffset: to)
        let rest = playlists.filter { q in !l.contains { $0.id == q.id } }
        playlists = rest + l
        order = playlists.map(\.id)
        remember()
    }
    /// The playlists of an account as rows of the sidebar; its Liked Music stands above them.
    func rows(_ p: Person) -> [Playlist] { playlists.filter { $0.who == p && !$0.isLiked } }

    func playlist(_ id: String) -> Playlist? { playlists.first { $0.id == id } }
    private func index() {
        var h: [String: [String]] = [:]
        for p in playlists where p.mine && p.who == active {
            for t in p.tracks {
                for k in [t.video, t.name] where h[k]?.contains(p.id) != true { h[k, default: []].append(p.id) }
            }
        }
        homes = h
        let l = Set(active.flatMap { playlist(Playlist.liked($0)) }?.tracks.map(\.video) ?? [])
        if l != likedNow { likedNow = l }
    }
    /// The playlists of one's own a song already stands in, under another upload too.
    func homes(_ t: Track) -> [Playlist] {
        let h = Set((homes[t.video] ?? []) + (homes[t.name] ?? []))
        return playlists.filter { h.contains($0.id) }
    }

    // MARK: sorting

    func songs(_ id: String) -> [Track] { sorted(playlist(id)?.tracks ?? [], sorts[id]) }
    func songs(_ a: Artist) -> [Track] {
        sorted(sheet(a).page?.songs ?? [], sorts["artist"] ?? Sort(by: .plays, up: false))
    }
    func songs(found s: Screen) -> [Track] { sorted(find(s).songs, sorts["search"]) }
    func songs(_ d: Disc) -> [Track] { sorted(sleeve(d).page?.songs ?? [], sorts[d.id]) }
    /// What lies on the disk: it plays without the internet.
    var files: [Track] { sorted(facts.fill(Shelf.shared.songs), sorts["downloads"] ?? Sort(by: .artist, up: true)) }
    func sleeve(_ d: Disc) -> Sleeve { sleeves[d] ?? Sleeve() }
    /// What of it the window shows: all, or what the words in the field leave.
    func sifted(_ l: [Track]) -> [Track] {
        sift.isEmpty
            ? l
            : l.filter { t in
                sift.allSatisfy {
                    t.title.localizedStandardContains($0) || t.artist.localizedStandardContains($0)
                        || (t.album ?? "").localizedStandardContains($0)
                }
            }
    }
    func sifted(_ words: String) -> Bool { sift.allSatisfy { words.localizedStandardContains($0) } }
    private func sorted(_ l: [Track], _ s: Sort?) -> [Track] {
        guard let s else { return l }
        func words(_ f: (Track) -> String) -> [Track] {
            l.map { ($0, f($0)) }.enumerated().sorted { a, b in
                // what is not known stands last both ways
                if a.element.1.isEmpty != b.element.1.isEmpty { return b.element.1.isEmpty }
                let c = a.element.1.localizedStandardCompare(b.element.1)
                return c == .orderedSame ? a.offset < b.offset : (c == .orderedAscending) == s.up
            }.map(\.element.0)
        }
        func numbers(_ f: (Track) -> Int?) -> [Track] {
            l.map { ($0, f($0)) }.enumerated().sorted { a, b in
                guard let x = a.element.1, let y = b.element.1 else {
                    return a.element.1 == nil && b.element.1 == nil ? a.offset < b.offset : a.element.1 != nil
                }
                return x == y ? a.offset < b.offset : (x < y) == s.up
            }.map(\.element.0)
        }
        switch s.by {
        case .title: return words(\.title)
        case .artist: return words(\.artist)
        case .playlist: return words { homes($0).first?.title ?? "" }
        case .released: return words { $0.released ?? "" }
        case .plays: return numbers(\.plays)
        case .time: return numbers { $0.seconds }
        }
    }
    func sort(_ key: String, _ s: Sort?) {
        sorts[key] = s
        remember()
        if key == "artist" {
            if case .artist(let a) = screen { player.follow(songs(a), .artist(a.id ?? a.name)) }
        } else if case .disc(let d) = screen, d.id == key {
            player.follow(songs(d), .disc(key))
        } else if key == "downloads" {
            player.follow(files, .files)
        } else if key != "search" {
            player.follow(songs(key), .playlist(key))
        }
    }
    private func followAll() {
        if case .playlist(let id)? = player.source, playlist(id) != nil { player.follow(songs(id), .playlist(id)) }
    }

    var source: Source? { source(screen) }
    func source(_ s: Screen) -> Source? {
        switch s {
        case .playlist(let id): .playlist(id)
        case .search(let q), .library(let q): .search(q)
        case .artist(let a): .artist(a.id ?? a.name)
        case .disc(let d): .disc(d.id)
        case .downloads: .files
        default: nil
        }
    }
    /// What is shown is still coming in.
    var coming: Bool {
        switch screen {
        case .search, .library: find(screen).searching
        case .artist(let a): !sheet(a).opened
        case .disc(let d): !sleeve(d).opened
        default: false
        }
    }
    var shown: [Track] {
        switch screen {
        case .playlist(let id): sifted(songs(id))
        case .search, .library: sorted(find(screen).songs, sorts["search"])
        case .artist(let a): sheet(a).tab == .songs ? songs(a) : []
        case .disc(let d): sifted(songs(d))
        case .downloads: sifted(files)
        default: []
        }
    }

    // MARK: going about

    /// A playlist of the library is that one, by whatever way it is come to.
    func proper(_ s: Screen) -> Screen {
        guard case .disc(let d) = s, !d.isAlbum, case let id = String(d.id.dropFirst(2)),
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
        case .albums(let p), .artists(let p):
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
        case .nowhere: ""
        }
    }
    func name(_ t: Leaf) -> String {
        if t.screen == .nowhere, !people.isEmpty { return "New Tab" }
        return title(t.screen).isEmpty ? t.name : title(t.screen)
    }
    func sounds(_ t: Leaf) -> Bool { player.playing && player.source != nil && player.source == source(t.screen) }
    @ObservationIgnored private var hush = false
    private func quiet(_ q: String) {
        hush = true
        query = q
        hush = false
    }  // the field follows the screen, not the other way round
    /// Esc in the field: the words are taken back, and the screen from before them comes back.
    func unask() {
        query = ""
        reach = .all
    }
    /// What the search fields are named by; what a new tab begins with; what stands in a tab's own field: the words of
    /// a search.
    static let site = "YouTube Music"
    var person: String? {
        get { nil }
        set {}
    }
    /// Home, unless it is taken out of the sidebar: then an empty sheet.
    var fresh: Screen { active.flatMap { hidden.contains($0.id + " home") ? nil : .home($0) } ?? .nowhere }
    func typed(_ s: Screen) -> String {
        switch s {
        case .search(let q), .library(let q): q
        default: ""
        }
    }
    func search(_ words: String) { if !enter(words) { query = words } }
    /// What is shown, named for the field that can look through it; nil: there is nothing to sift.
    var place: String? {
        switch screen {
        case .playlist, .albums, .artists, .disc, .downloads: title(screen)
        default: nil
        }
    }

    // MARK: links

    @ObservationIgnored private var typed = 0  // how long the words in the field were: a paste comes all at once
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
                : id.hasPrefix("MPRE") || id.hasPrefix("VL") ? .disc(Disc(id: id, title: "")) : nil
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
    /// song marked in it, and nothing begins
    /// to play by itself; one that is on no album plays, for there is nothing to show.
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
                    guard let id = t.albumID else {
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

    // MARK: the whole screen, the keys

    var isWhole: Bool { whole != nil }
    var canWhole: Bool { player.current != nil }
    func toggleWhole() { whole = whole == nil ? .song : nil }
    func leaveWhole() { leave() }
    func endWhole() { whole = nil }
    var canPickAll: Bool { whole == nil && !shown.isEmpty }
    func pickAll() { picked = Set(shown.map(\.id)) }
    var canRemovePicked: Bool {
        if screen == .downloads {
            whole == nil && !picked.isEmpty
        } else if case .playlist(let id) = screen {
            whole == nil && !picked.isEmpty && playlist(id)?.takes == true
        } else {
            false
        }
    }
    /// Of what is seen: a song marked and then hidden by the words in the field stays.
    func removePicked() {
        if screen == .downloads, canRemovePicked {
            let l = Set(shown.filter { picked.contains($0.id) }.map(\.video))
            picked = []
            Shelf.shared.remove(l, undo)
            return
        }
        if case .playlist(let id) = screen, canRemovePicked { remove(picked.intersection(shown.map(\.id)), from: id) }
    }
    func know() { Shelf.shared.know(playlists.flatMap(\.tracks) + laidPages.flatMap(\.songs)) }

    private func part(_ l: [Track], _ s: Sheet, _ a: Artist) {
        s.page?.songs = facts.fill(
            l.map {
                var t = $0
                t.entry = nil
                return t
            })
        player.follow(songs(a), .artist(a.id ?? a.name))
    }
    private func load(_ a: Artist) {
        let k = a.id ?? a.name
        let s = sheets[k] ?? Sheet()
        sheets[k] = s
        s.fault = nil
        s.short = nil
        s.opened = false
        s.work?.cancel()
        s.work = Task {
            do {
                var p = try await YouTube.shared.artist(a)
                guard !Task.isCancelled else { return }
                // Read anew: what stands there stays until all the new is here, so the list does not fall to five songs
                // and grow again.
                let had = p.more == nil ? nil : s.page?.songs
                p.songs = had ?? facts.fill(p.songs)
                s.page = p
                if let more = p.more {
                    let all = try await YouTube.shared.tracks(
                        of: more, who: nil, part: { l in if had == nil { await self.part(l, s, a) } })
                    guard !Task.isCancelled else { return }
                    part(all, s, a)
                }
                s.opened = true
                await facts.years(s.page?.songs ?? []) { [self] in
                    if !Task.isCancelled, let l = s.page?.songs {
                        s.page?.songs = facts.fill(l)
                        player.follow(songs(a), .artist(k))
                    }
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled {
                    s.opened = true
                    if s.page == nil {
                        s.fault = error.localizedDescription
                    } else {
                        s.short = error.localizedDescription
                    }
                }
            }
        }
    }
    private func look() {
        let long = query.count - typed
        typed = query.count
        guard !hush else { return }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A link pasted is opened at once; one typed letter by letter, on Return.
        if long > 8, enter(q) { return }
        if reach == .here, place != nil {
            sift = q.split(separator: " ").map(String.init)
            return
        }
        let on =
            switch screen {
            case .search, .library: true
            default: false
            }
        if q.isEmpty {
            if on { if back.isEmpty { nav.put(fresh) } else { goBack() } }
            return
        }
        // The first letter leads to the search, the next ones only change it: Back goes from it to where one was.
        let to: Screen = reach == .library ? .library(q) : .search(q)
        if on {
            if screen != to {
                finds[screen]?.work?.cancel()
                finds[to] = nil
                hold { nav.put(to) }
            }
        } else {
            hold { nav.go(to) }
        }
    }
    /// The field keeps what is typed, a space at its end too, and goes on looking where it looked.
    private func hold(_ f: () -> Void) {
        let q = query
        let r = reach
        hush = true
        f()
        hush = true
        query = q
        reach = r
        hush = false
    }
    func ask(_ q: String) {
        let s = screen
        let near = if case .library = s { true } else { false }
        let f = finds[s] ?? Find()
        finds[s] = f
        f.work?.cancel()
        sorts["search"] = nil
        f.fault = nil
        f.searching = true
        // One's own are there with the letter; YouTube's come after them.
        let w = q.lowercased().split(separator: " ")
        var seen = Set<String>()
        func fits(_ l: String...) -> Bool { w.allSatisfy { x in l.contains { $0.localizedStandardContains(x) } } }
        let mine = playlists.filter { $0.who == active }.flatMap(\.tracks).filter {
            fits($0.title, $0.artist) && seen.insert($0.video).inserted
        }.map {
            var t = $0
            t.entry = nil
            t.list = nil
            return t
        }
        f.songs = mine
        if near, let h = active.flatMap({ has[$0] }) {
            f.discs =
                h.albums.filter { fits($0.title, $0.sub) }
                + laidBy().filter { d in fits(d.title, d.sub) && !h.albums.contains { $0.id == d.id } }
            f.artists = h.stars.filter { fits($0.artist.name) }.map {
                ArtistPage(artist: $0.artist, art: $0.art, songs: [])
            }
        }
        f.work = Task {
            try? await Task.sleep(for: .milliseconds(180))  // while one types, not a question for every letter
            guard !Task.isCancelled else { return }
            do {
                let r =
                    if near {
                        if let active { try await YouTube.shared.search(q, in: active) } else { YouTube.Found() }
                    } else { try await YouTube.shared.search(q) }
                guard !Task.isCancelled else { return }
                let plays = Dictionary(r.songs.map { ($0.video, $0.plays) }, uniquingKeysWith: { a, _ in a })
                let own = mine.map { t in
                    var t = t
                    if t.plays == nil { t.plays = plays[t.video] ?? nil }
                    return t
                }
                if near {
                    let a = Set(f.artists.map(\.artist.id))
                    let d = Set(f.discs)
                    f.artists += r.artists.filter { !a.contains($0.artist.id) }
                    f.discs += r.discs.filter { !d.contains($0) }
                } else {
                    f.artists = r.artists
                    f.discs = r.discs
                    f.lists = r.lists
                }
                f.songs = own + facts.fill(r.songs.filter { !seen.contains($0.video) })
                f.searching = false
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    if screen == s { player.journal.note("search", ["words": q]) }
                }  // what was looked for, not every letter on the way
                await facts.years(f.songs) { [self] in if !Task.isCancelled { f.songs = facts.fill(f.songs) } }
            } catch is CancellationError {} catch {
                if !Task.isCancelled {
                    if !near {
                        f.artists = []
                        f.discs = []
                        f.lists = []
                    }
                    f.searching = false
                    f.fault = error.localizedDescription
                }
            }
        }
    }
    /// The page of an album or a playlist of others whose songs are on the disk is kept beside them.
    private static let pages = folder.appending(path: "Pages")
    private static func shelved(_ d: Disc) -> DiscPage? {
        (try? Data(contentsOf: pages.appending(path: d.id + ".json"))).flatMap {
            try? JSONDecoder().decode(DiscPage.self, from: $0)
        }
    }
    /// The albums that lie on the disk, saved to the library or not: the search in it finds them.
    private func laidBy() -> [Disc] {
        laidPages.filter { p in keeps(p.disc) || p.songs.contains { Shelf.shared.have[$0.video] != nil } }.map { p in
            var d = p.disc
            if d.sub.isEmpty { d.sub = p.artists.map(\.name).joined(separator: ", ") }
            return d
        }
    }
    private var laidPages: [DiscPage] {
        if let paged { return paged }
        let l = ((try? FileManager.default.contentsOfDirectory(at: Self.pages, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { u in (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(DiscPage.self, from: $0) }
            }
        paged = l
        return l
    }
    @ObservationIgnored private var paged: [DiscPage]?
    private func put(_ p: DiscPage, _ d: Disc) {
        paged = nil
        try? FileManager.default.createDirectory(at: Self.pages, withIntermediateDirectories: true)
        try? JSONEncoder().encode(p).write(to: Self.pages.appending(path: d.id + ".json"), options: .atomic)
    }
    private func shelve(_ d: Disc, _ s: Sleeve) {
        guard let p = s.page, keeps(p.disc) || p.songs.contains(where: { Shelf.shared.have[$0.video] != nil }) else {
            return
        }
        put(p, d)
    }
    /// Its songs have just been asked for: they will be on the disk, and so is the page to be.
    func shelve(_ d: Disc) { if let p = sleeves[d]?.page { put(p, d) } }
    private func part(_ l: [Track], _ s: Sleeve, _ d: Disc) {
        s.page?.songs = facts.fill(
            l.map {
                var t = $0
                t.entry = nil
                t.list = nil
                return t
            })
        player.follow(songs(d), .disc(d.id))
    }
    private func load(_ d: Disc) {
        let s = sleeves[d] ?? Sleeve()
        sleeves[d] = s
        // one that lies on the disk is there at once, and without the internet
        if s.page == nil { s.page = Self.shelved(d) }
        s.fault = nil
        s.short = nil
        s.opened = false
        s.work?.cancel()
        s.work = Task {
            do {
                // A guest is not shown a playlist only its keeper may see.
                var who: Person?
                var p: DiscPage
                do { p = try await YouTube.shared.disc(d) } catch let f as Fault {
                    guard !d.isAlbum, let active, f.grave else { throw f }
                    who = active
                    p = try await YouTube.shared.disc(d, who: active)
                }
                guard !Task.isCancelled else { return }
                let had = p.next == nil ? nil : s.page?.songs
                p.songs = had ?? facts.fill(p.songs)
                s.page = p
                if let next = p.next {
                    let all = try await YouTube.shared.tracks(
                        of: next, who: who, part: { l in if had == nil { await self.part(l, s, d) } })
                    guard !Task.isCancelled else { return }
                    part(all, s, d)
                } else {
                    player.follow(songs(d), .disc(d.id))
                }
                s.opened = true
                shelve(d, s)
                if !d.isAlbum {
                    await facts.years(s.page?.songs ?? []) { [self] in
                        if !Task.isCancelled, let l = s.page?.songs { s.page?.songs = facts.fill(l) }
                    }
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled {
                    s.opened = true
                    if s.page == nil {
                        s.fault = error.localizedDescription
                    } else {
                        s.short = error.localizedDescription
                    }
                }
            }
        }
    }
    /// The whole discography, once its page is looked at: the artist's own shows only the first ten.
    func more(_ a: Artist, _ tab: Sheet.Tab) {
        let s = sheet(a)
        let k: WritableKeyPath<ArtistPage, ArtistPage.Discs> = tab == .albums ? \.albums : \.singles
        guard tab != .songs, let m = s.page?[keyPath: k].more else { return }
        s.page?[keyPath: k].more = nil
        Task {
            if let l = try? await YouTube.shared.discography(m), !l.isEmpty {
                s.page?[keyPath: k].all = l
            } else {
                s.page?[keyPath: k].more = m
            }
        }
    }
    func goToCurrent() {
        called += 1
        guard let t = player.mark?.0 else { return }
        switch player.source {
        case .playlist(let id)?:
            open(.playlist(id))
            picked = [t.id]
            reveal = t.id
        case .disc(let id)?:
            open(.disc(sleeves.keys.first { $0.id == id } ?? Disc(id: id, title: "")))
            picked = [t.id]
        case .files?:
            open(.downloads)
            picked = [t.id]
        default: break
        }
    }

    // MARK: changing

    private func change(_ what: String, _ work: @escaping @MainActor () async throws -> Void) {
        count += 1
        let n = count
        let before = edits
        pending[n] = what
        edits = Task {
            await before?.value
            // The account's way is broken: the changes after it would each wait only to hear the same.
            do {
                if let cut { throw cut }
                try await work()
            } catch {
                lost.append("\(what) \(error.localizedDescription)")
                if let f = error as? Fault, f.grave { cut = f }
            }
            pending[n] = nil
            changed = .now
            if pending.isEmpty { cut = nil }
            guard pending.isEmpty else { return }
            // One that failed does not stop the others. After the last the screen goes back to what YouTube has, and
            // each is told.
            if !lost.isEmpty {
                playlists = dressed(sure)
                followAll()
                if !closing {
                    tell(Self.told(lost))
                    lost = []
                }
            }
            // The truth is read again: the new places' ids, the save tokens, and whatever did not go through.
            if !closing { refresh() }
        }
    }
    private static func told(_ l: [String]) -> String {
        l.prefix(8).joined(separator: "\n") + (l.count > 8 ? "\nAnd \(l.count - 8) more." : "")
    }
    /// Before the app closes: everything changed has reached YouTube (nil), or what has not.
    func settled() async -> String? {
        closing = true
        _ = try? await within(30) { @MainActor [self] in while let e = edits, !pending.isEmpty { await e.value } }
        remember()
        let l = lost + pending.sorted { $0.key < $1.key }.map { "\($0.value) No answer yet." }
        return l.isEmpty ? nil : Self.told(l)
    }

    private func set(_ id: String, _ f: (inout [Track]) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.move) { f(&playlists[i].tracks) }
        player.follow(songs(id), .playlist(id))
    }
    private func done(_ id: String, _ f: (inout [Track]) -> Void) {
        if let i = sure.firstIndex(where: { $0.id == id }) {
            f(&sure[i].tracks)
            keep()
        }
    }

    @discardableResult private func settle(_ t: Track, _ entry: String, _ id: String) -> String {
        let mine = t.id
        var known = t
        known.entry = entry
        real[t.entry!] = entry
        player.rename(mine, entry)
        set(id) { l in if let i = l.firstIndex(where: { $0.id == mine }) { l[i].entry = entry } }
        if picked.remove(mine) != nil { picked.insert(known.id) }
        return known.id
    }
    /// The place's id as it is now: a place just made was renamed when YouTube answered.
    private func now(_ t: Track) -> String {
        var t = t
        if let e = t.entry, let r = real[e] { t.entry = r }
        return t.id
    }

    /// A song added to a playlist is saved to the library too: `canticum-cli save-added on`.
    static var saves: Bool {
        get { UserDefaults.standard.bool(forKey: "saves") }
        set { UserDefaults.standard.set(newValue, forKey: "saves") }
    }
    private func log(_ what: String, _ t: Track, _ p: Playlist?) {
        player.journal.note(
            what, ["video": t.video, "title": t.title, "artist": t.artist, "playlist": p?.title, "playlistID": p?.id])
    }
    func add(_ songs: [Track], to id: String) {
        guard let p = playlist(id) else { return }
        if p.isLiked, let who = p.who {
            for t in songs { rate(t, .like, who) }
            return
        }
        guard p.mine, !filling.contains(p.who ?? Person("")) else { return }  // filling: what it holds is not known yet
        var have = Set(p.tracks.map(\.video))
        let new = songs.filter { s in !homes(s).contains { $0.id == id } && have.insert(s.video).inserted }.map {
            var t = $0
            t.list = id
            t.entry = "new-" + UUID().uuidString
            return t
        }
        guard !new.isEmpty else { return }
        set(id) { $0 += new }
        for t in new { log("add", t, p) }
        for t in new {
            change("\(t.title) was not added to \(p.title).") { [self] in
                let entry = try await YouTube.shared.add(t.video, to: id, owner(id))
                added.insert(settle(t, entry, id))
                done(id) {
                    var t = t
                    t.entry = entry
                    $0.append(t)
                }
                Shelf.shared.want([t])
            }
        }
        undo.registerUndo(withTarget: self) { me in me.remove(Set(new.map(me.now)), from: id) }
        undo.setActionName("Add to \(p.title)")
    }
    func remove(_ ids: Set<String>, from id: String) {
        guard let p = playlist(id) else { return }
        let gone = p.tracks.enumerated().filter { ids.contains($0.element.id) }
        guard !gone.isEmpty else { return }
        if p.isLiked, let who = p.who {
            picked = []
            for (_, t) in gone { rate(t, .none, who) }
            return
        }
        set(id) { $0.removeAll { ids.contains($0.id) } }
        picked = []
        for (_, t) in gone { log("remove", t, p) }
        for (_, t) in gone {
            change("\(t.title) was not removed from \(p.title).") { [self] in
                var t = t
                // nil: its adding did not go through, there is nothing to take out
                t.entry = t.entry.flatMap { real[$0] ?? ($0.hasPrefix("new-") ? nil : $0) }
                if t.entry != nil {
                    try await YouTube.shared.remove(t, from: id, owner(id))
                    done(id) { $0.removeAll { $0.id == t.id } }
                }
            }
        }
        undo.registerUndo(withTarget: self) { me in me.restore(gone.map { ($0.offset, $0.element) }, to: id) }
        undo.setActionName(gone.count == 1 ? "Remove Song" : "Remove Songs")
    }
    /// Undo of a removal: each song comes back to the place it had.
    private func restore(_ gone: [(Int, Track)], to id: String) {
        // A song whose removal YouTube did not take stands there still: not put back a second time.
        let here = Set(playlist(id)?.tracks.map(\.id) ?? [])
        let gone = gone.filter { !here.contains(now($0.1)) }
        guard !gone.isEmpty else { return }
        let back = gone.map { n, t in
            var t = t
            t.entry = "new-" + UUID().uuidString
            return (n, t)
        }
        let name = playlist(id)?.title ?? ""
        for (_, t) in back { log("add", t, playlist(id)) }
        let was = Dictionary(uniqueKeysWithValues: zip(back.map(\.1.id), gone.map(\.1)))
        set(id) { l in for (n, t) in back { l.insert(t, at: min(n, l.count)) } }
        // From the last one: the song after it is then already in its place on the server.
        for (n, t) in back.reversed() {
            change("\(t.title) was not put back into \(name).") { [self] in
                if let o = was[t.id],
                    sure.first(where: { $0.id == id })?.tracks.contains(where: { $0.id == now(o) }) == true
                {
                    return
                }  // its removal has failed meanwhile
                let entry = try await YouTube.shared.add(t.video, to: id, owner(id))
                settle(t, entry, id)
                done(id) {
                    var t = t
                    t.entry = entry
                    $0.append(t)
                }
                if let l = playlist(id)?.tracks, let i = l.firstIndex(where: { $0.entry == entry }),
                    let next = l[(i + 1)...].first(where: { $0.entry?.hasPrefix("new-") == false })?.entry
                {
                    try await YouTube.shared.move(entry, before: next, in: id, owner(id))
                    done(id) { l in
                        if let a = l.firstIndex(where: { $0.entry == entry }) {
                            let t = l.remove(at: a)
                            l.insert(t, at: l.firstIndex { $0.entry == next } ?? min(n, l.count))
                        }
                    }
                }
            }
        }
        undo.registerUndo(withTarget: self) { me in me.remove(Set(back.map { me.now($0.1) }), from: id) }
        undo.setActionName(gone.count == 1 ? "Remove Song" : "Remove Songs")
    }

    /// Who changes this playlist.
    private func owner(_ id: String) throws -> Person {
        guard let p = playlist(id)?.who ?? active else { throw Fault.signedOut(nil) }
        return p
    }
    /// The number YouTube has for a place, which a place just made got only with the answer.
    private func entry(_ id: String) -> String {
        let e = id.split(separator: "/").last.map(String.init) ?? id
        return real[e] ?? e
    }

    /// Songs drawn to another place of a playlist: before `next`, or to its end.
    func arrange(_ ids: [String], before next: String?, in id: String) {
        guard let l = playlist(id)?.tracks, !ids.contains(where: { $0 == next }) else { return }
        // In the order they stand in; each goes right before the same neighbour.
        arrange(l.filter { ids.contains($0.id) }.map { ($0.id, next) }, in: id)
    }
    private func arrange(_ moves: [(String, String?)], in id: String) {
        guard let p = playlist(id), p.mine else { return }
        var l = p.tracks
        var back: [(String, String?)] = []
        var real: [(Track, Track?)] = []
        for (m, n) in moves {
            let m = entry(m)
            let n = n.map(entry)
            guard let i = l.firstIndex(where: { $0.entry.map(entry) == m }) else { continue }
            let next = i + 1 < l.count ? l[i + 1] : nil
            let t = l.remove(at: i)
            let to = n.flatMap { n in l.firstIndex { $0.entry.map(entry) == n } } ?? l.count
            l.insert(t, at: to)
            let after = to + 1 < l.count ? l[to + 1] : nil
            if next?.id != after?.id {
                back.append((t.id, next?.id))
                real.append((t, after))
            }
        }
        guard !real.isEmpty else { return }
        set(id) { $0 = l }
        for (t, n) in real {
            log("move", t, p)
            change("\(t.title) was not moved in \(p.title).") { [self] in
                let m = entry(t.id)
                let n = n.map { entry($0.id) }
                try await YouTube.shared.move(m, before: n, in: id, owner(id))
                done(id) { l in
                    if let i = l.firstIndex(where: { $0.entry == m }) {
                        let t = l.remove(at: i)
                        l.insert(t, at: n.flatMap { n in l.firstIndex { $0.entry == n } } ?? l.count)
                    }
                }
            }
        }
        undo.registerUndo(withTarget: self) { me in me.arrange(back.reversed(), in: id) }
        undo.setActionName(real.count == 1 ? "Move Song" : "Move Songs")
    }

    // MARK: likes, what is kept, who is followed

    private func key(_ video: String, _ p: Person) -> String { p.id + " " + video }
    /// In whose name the song in the player is rated and told of: the one whose list it plays from, or else the one in
    /// whose name everything is done.
    var singer: Person? {
        if case .playlist(let id)? = player.source, let p = playlist(id)?.who {
            p
        } else {
            player.owner.flatMap { signed.contains($0) ? $0 : nil } ?? active
        }
    }
    func liking(_ t: Track) -> Liking {
        guard let p = singer else { return .none }
        return ratings[key(t.video, p)]
            ?? (playlist(Playlist.liked(p))?.tracks.contains { $0.video == t.video } == true ? .like : .none)
    }
    /// Whether a row bears the mark of a liked song: by the account in whose name everything is done.
    func likes(_ t: Track) -> Bool {
        guard let active else { return false }
        return ratings[key(t.video, active)].map { $0 == .like } ?? likedNow.contains(t.video)
    }
    /// The saved albums in the order chosen.
    func albums(_ p: Person) -> [Disc] {
        let l = has[p]?.albums ?? []
        func by(_ f: (Disc) -> String) -> [Disc] {
            l.sorted {
                let c = f($0).localizedStandardCompare(f($1))
                return c == .orderedSame
                    ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : c == .orderedAscending
            }
        }
        func year(_ up: Bool) -> [Disc] {
            l.sorted { a, b in
                guard let x = a.year, let y = b.year else { return a.year != nil }
                return x == y ? a.title.localizedStandardCompare(b.title) == .orderedAscending : (x < y) == up
            }
        }
        return switch shelved {
        case .title: by(\.title)
        case .artist: by(\.whose)
        case .newest: year(false)
        case .oldest: year(true)
        }
    }
    /// A press on what is on already takes it back.
    func rate(_ t: Track, _ l: Liking) {
        guard let p = singer else { return }
        rate(t, liking(t) == l ? .none : l, p)
    }
    private func rate(_ t: Track, _ l: Liking, _ p: Person) {
        let id = Playlist.liked(p)
        let k = key(t.video, p)
        let old = ratings[k] ?? (playlist(id)?.tracks.contains { $0.video == t.video } == true ? .like : .none)
        guard old != l else { return }
        ratings[k] = l
        player.journal.note(
            l == .none ? "unlike" : l.rawValue, ["video": t.video, "title": t.title, "artist": t.artist])
        func put(_ l: inout [Track], _ on: Bool) {
            l.removeAll { $0.video == t.video }
            if on {
                var t = t
                t.list = id
                t.entry = "liked-" + t.video
                l.insert(t, at: 0)
            }
        }
        set(id) { put(&$0, l == .like) }
        change(
            l == .none
                ? "The mark of \(t.title) was not taken back."
                : "\(t.title) was not \(l == .like ? "liked" : "disliked")."
        ) { [self] in
            do { try await YouTube.shared.rate(t.video, l, p) } catch {
                ratings[k] = old
                throw error
            }
            done(id) { put(&$0, l == .like) }
            if l == .like { Shelf.shared.want([t]) }
        }
        undo.registerUndo(withTarget: self) { me in me.rate(t, old, p) }
        undo.setActionName(l == .like ? "Like" : l == .dislike ? "Dislike" : "Remove Like")
    }
    func keeps(_ d: Disc, _ who: Person? = nil) -> Bool {
        guard let active = who ?? active else { return false }
        return d.isAlbum
            ? has[active]?.albums.contains { $0 == d || ($0.list != nil && $0.list == d.list) } == true
            : playlist(Playlist.kept(String(d.id.dropFirst(2)), active)) != nil
    }
    /// Nothing to add or take out: it is the account's own.
    func owns(_ d: Disc) -> Bool {
        if case .playlist(let id) = proper(.disc(d)) {
            playlist(id)?.own != false || playlist(id)?.isLiked == true
        } else {
            false
        }
    }
    func keep(_ d: Disc, _ on: Bool, _ who: Person? = nil) {
        guard let p = who ?? active, let list = d.list else { return }
        let was = has[p]?.albums ?? []
        let id = Playlist.kept(list, p)
        player.journal.note(on ? "save" : "unsave", ["title": d.title, "id": d.id])
        if d.isAlbum {
            withAnimation(Motion.move) {
                if on {
                    has[p, default: Has()].albums.insert(d, at: 0)
                } else {
                    has[p]?.albums.removeAll { $0 == d || $0.list == list }
                }
            }
            keepHas()
        } else if on {
            playlists.append(
                Playlist(id: id, title: d.title, art: d.art, tracks: sleeve(d).page?.songs ?? [], who: p, own: false))
        } else {
            withAnimation(Motion.move) { playlists.removeAll { $0.id == id } }
        }
        if !on { tidy() }
        change("\(d.title) was not \(on ? "added to" : "removed from") the library.") { [self] in
            do { try await YouTube.shared.keep(list, on, p) } catch {
                if d.isAlbum {
                    has[p]?.albums = was
                    keepHas()
                }
                throw error
            }
            if !d.isAlbum {
                if on, let q = playlist(id) { sure.append(q) } else { sure.removeAll { $0.id == id } }
                keep()
            }
        }
        undo.registerUndo(withTarget: self) { me in me.keep(d, !on, p) }
        undo.setActionName(on ? "Add to Library" : "Remove from Library")
    }
    func follows(_ a: Artist) -> Bool {
        guard let active, let id = a.id else { return false }
        return has[active]?.stars.contains { $0.artist.id == id } == true
    }
    func follow(_ a: Artist, _ art: String?, _ on: Bool, _ who: Person? = nil) {
        guard let p = who ?? active, let id = a.id else { return }
        let was = has[p]?.stars ?? []
        player.journal.note(on ? "subscribe" : "unsubscribe", ["artist": a.name, "id": id])
        withAnimation(Motion.move) {
            if on {
                has[p, default: Has()].stars.append(Star(artist: a, art: art))
                has[p]?.stars.sort { $0.artist.name.localizedStandardCompare($1.artist.name) == .orderedAscending }
            } else {
                has[p]?.stars.removeAll { $0.artist.id == id }
            }
        }
        keepHas()
        change("\(a.name) was not \(on ? "subscribed" : "unsubscribed") to.") { [self] in
            do { try await YouTube.shared.follow(id, on, p) } catch {
                has[p]?.stars = was
                keepHas()
                throw error
            }
        }
        undo.registerUndo(withTarget: self) { me in me.follow(a, art, !on, p) }
        undo.setActionName(on ? "Subscribe" : "Unsubscribe")
    }

    /// What YouTube says of a song, unless one has said something else meanwhile.
    func learned(_ video: String, _ l: Liking, _ p: Person, was: Liking?) {
        if ratings[key(video, p)] == was { ratings[key(video, p)] = l }
    }
    func feed(_ p: Person, _ f: Front) { if feeds[p] !== f { feeds[p] = f } }

    // MARK: the accounts

    func hand(to p: Person) {
        if active != p { active = p }
        speak()
    }
    /// The sound is asked for in the name of the one whose list it is.
    private func speak() {
        let p = active
        Task { await YouTube.shared.speak(as: p) }
    }
    func signIn(_ p: Person?) {
        SignIn.show(p) { [weak self] all in
            guard let self, let p = all.first else { return }
            people = Person.cards
            signed.formUnion(all)
            told = []
            Task {
                await YouTube.shared.renew()
                self.hand(to: p)
                self.refreshing?.cancel()
                await self.refreshing?.value
                self.again()
            }
        }
    }
    func askOut(_ p: Person) { leaving = p }
    /// The account and all that is kept of it here goes; at Google nothing changes, and the songs on the disk stay.
    func signOut(_ p: Person) {
        Session.remove(p)
        Person.remove(p)
        people = Person.cards
        signed.remove(p)
        if case .playlist(let id)? = player.source, playlist(id)?.who == p { player.stop() }
        refreshing?.cancel()
        has[p] = nil
        feeds[p] = nil
        keepHas()
        hidden = hidden.filter { !$0.hasPrefix(p.id + " ") }
        ratings = ratings.filter { !$0.key.hasPrefix(p.id + " ") }
        sure.removeAll { $0.who == p }
        keep()
        undo.removeAllActions()
        if active == p { active = people.first.map { Person($0.id) } }
        playlists.removeAll { $0.who == p }
        tidy()
        remember()
        if people.isEmpty {
            player.stop()
            nav.go(.nowhere)
        }
        Task { await YouTube.shared.renew() }
        speak()
    }

    /// A change of the queue, undone by ⌘Z like any other.
    func queued(_ name: String, _ f: () -> Void) {
        let was = player.coming
        f()
        guard was.map(\.id) != player.coming.map(\.id) else { return }
        undo.registerUndo(withTarget: self) { me in me.queued(name) { me.player.putBack(was) } }
        undo.setActionName(name)
    }

    // MARK: the playlists themselves

    /// The songs that wait for the name of their new playlist.
    @ObservationIgnored private var waiting: [Track] = []
    /// A line for its name opens in the sidebar; until the name is given nothing is made.
    func new(with songs: [Track] = []) {
        whole = nil
        waiting = songs
        naming = ""
    }
    func named(_ title: String) {
        let id = naming
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let songs = waiting
        naming = nil
        waiting = []
        guard let id, !t.isEmpty else { return }
        if id.isEmpty { create(t, songs) } else { rename(id, t) }
    }
    private func create(_ title: String, _ songs: [Track]) {
        // It stands there at once under a name of ours; YouTube's own comes with the answer.
        guard let who = active else { return }
        let mine = "new-" + UUID().uuidString
        let stood = screen
        player.journal.note("new playlist", ["playlist": title])
        withAnimation(Motion.move) {
            playlists.append(
                Playlist(id: mine, title: title, art: nil, tracks: [], who: who, own: true, privacy: "PRIVATE"))
        }
        change("The playlist \(title) was not made.") { [self] in
            let id: String
            do { id = try await YouTube.shared.create(title, who) } catch {
                forget(mine)
                throw error
            }
            sure.append(Playlist(id: id, title: title, art: nil, tracks: [], who: who, own: true, privacy: "PRIVATE"))
            keep()
            if let i = playlists.firstIndex(where: { $0.id == mine }) { playlists[i].id = id }
            order = playlists.map(\.id)
            remember()
            // Whoever has gone elsewhere meanwhile is not pulled back.
            if songs.isEmpty { if screen == stood { open(.playlist(id)) } } else { add(songs, to: id) }
        }
    }
    /// Not yet at YouTube: nothing can be done with it but wait.
    func isNew(_ p: Playlist) -> Bool { p.id.hasPrefix("new-") }
    private func rename(_ id: String, _ title: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }), playlists[i].title != title else { return }
        let old = playlists[i].title
        playlists[i].title = title
        player.journal.note("rename playlist", ["playlist": title, "was": old, "playlistID": id])
        change("\(old) was not renamed.") { [self] in
            try await YouTube.shared.rename(id, title, owner(id))
            if let i = sure.firstIndex(where: { $0.id == id }) {
                sure[i].title = title
                keep()
            }
        }
        undo.registerUndo(withTarget: self) { me in me.rename(id, old) }
        undo.setActionName("Rename Playlist")
    }
    func show(_ p: Playlist, to privacy: String) {
        guard let i = playlists.firstIndex(where: { $0.id == p.id }), let old = playlists[i].privacy, old != privacy
        else { return }
        playlists[i].privacy = privacy
        change("Who can see \(p.title) was not changed.") { [self] in
            try await YouTube.shared.show(p.id, to: privacy, owner(p.id))
            if let i = sure.firstIndex(where: { $0.id == p.id }) {
                sure[i].privacy = privacy
                keep()
            }
        }
        undo.registerUndo(withTarget: self) { me in if let p = me.playlist(p.id) { me.show(p, to: old) } }
        undo.setActionName("Privacy")
    }
    /// A picture of one's own on the playlist: the middle square of it, no bigger than YouTube keeps.
    func cover(_ p: Playlist, _ file: URL) { cover(p, .init(file: file)) }
    private final class Picture {
        var file: URL?, data: Data?
        init(file: URL? = nil) { self.file = file }
    }
    private func cover(_ p: Playlist, _ new: Picture) {
        let id = p.id
        change("The cover of \(p.title) was not changed.") { [self] in
            let who = try owner(id)
            let file = new.file
            let data = new.data
            guard
                let d = await Task.detached(operation: {
                    data.flatMap(Pictures.square(data:)) ?? file.flatMap(Pictures.square)
                }).value
            else { throw Fault.refused("This file is not a picture.") }
            // A cover of one's own that is there now is taken first, as big as YouTube still gives it; without it
            // nothing is replaced, for it could not be put
            // back. The one YouTube makes of the songs cannot be: it has no key for that.
            var old: Picture?
            if let u = try await YouTube.shared.cover(of: id, who), u.contains("studio_square_thumbnail") {
                guard let at = URL(string: u), let b = await Pictures.shared.bytes(at) else {
                    throw Fault.refused("The cover it has now could not be kept.")
                }
                old = Picture()
                old?.data = b
            }
            try await YouTube.shared.cover(id, d, who)
            if let i = playlists.firstIndex(where: { $0.id == id }),
                let u = try? await YouTube.shared.cover(of: id, who)
            {
                playlists[i].art = u
            }
            if let old {
                undo.registerUndo(withTarget: self) { me in if let p = me.playlist(id) { me.cover(p, old) } }
                undo.setActionName("Change Cover")
            }
        }
    }
    /// Asked first (`doomed`): YouTube gives a deleted playlist back to nobody. What plays from it plays on; the files
    /// stay.
    func delete(_ p: Playlist) {
        player.journal.note("delete playlist", ["playlist": p.title, "playlistID": p.id])
        withAnimation(Motion.move) { forget(p.id) }
        undo.removeAllActions()  // an undo made for its songs would have no place to go to
        change("The playlist \(p.title) was not deleted.") { [self] in
            try await YouTube.shared.delete(p.id, p.who ?? owner(p.id))
            sure.removeAll { $0.id == p.id }
            keep()
        }
    }
    private func forget(_ id: String) {
        playlists.removeAll { $0.id == id }
        sorts[id] = nil
        player.rounds.forget(id)
        tidy()
        remember()
    }

    var busy: Bool { !pending.isEmpty || refreshing != nil }
    var changing: Bool { !pending.isEmpty }

    // MARK: links

    func address(_ s: Screen) -> String? {
        switch s {
        case .playlist(let id): "https://music.youtube.com/playlist?list=\(Playlist.real(id))"
        case .artist(let a): a.id.map { "https://music.youtube.com/channel/\($0)" }
        case .disc(let d):
            d.isAlbum
                ? "https://music.youtube.com/\(d.list.map { "playlist?list=\($0)" } ?? "browse/\(d.id)")"
                : "https://music.youtube.com/playlist?list=\(d.id.dropFirst(2))"
        case .home: "https://music.youtube.com"
        case .albums: "https://music.youtube.com/library/albums"
        case .artists: "https://music.youtube.com/library/artists"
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
    private func put(_ s: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.joined(separator: "\n"), forType: .string)
    }
}

/// The address without its size: with =s0 it is the picture as it was given to YouTube.
func base(_ url: String) -> String { String(url.prefix { $0 != "=" }) }

extension Library {
    /// After a trouble: the list, the song that stood still and the downloads go on.
    func again() {
        refresh(asked: true)
        if player.current != nil, player.fault != nil { player.toggle() }
        Shelf.shared.go()
    }
    func playOrPause() {
        if player.current != nil {
            player.toggle()
        } else if let source, let t = shown.first(where: { picked.contains($0.id) }) {
            player.play(t, from: shown, source)
        } else if let source {
            player.play(all: shown, source, shuffled: player.shuffle)
        }
    }
}

/// Covers: in memory while the app runs, on disk in the app's own folder.
@MainActor final class Pictures {
    static let shared = Pictures()
    struct Shot: @unchecked Sendable {
        var image: CGImage, focus: Double
        var wide: Double { Double(image.width) / Double(image.height) }
    }  // @unchecked: a CGImage is never changed once made
    private let memory = NSCache<NSString, NSImage>()
    private var jobs: [String: Task<NSImage?, Never>] = [:]
    private var shots: [(String, Shot)] = []  // the photos of the last artists; one is some 15 MB
    func shot(_ url: String) -> Shot? { shots.first { $0.0 == url }?.1 }
    func keep(_ s: Shot, _ url: String) {
        shots.removeAll { $0.0 == url }
        shots.append((url, s))
        if shots.count > 6 { shots.removeFirst() }
    }
    func bytes(_ u: URL) async -> Data? {
        guard let (d, r) = try? await net.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }
    private let net: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(
            memoryCapacity: 0, diskCapacity: 150 << 20, directory: Library.folder.appending(path: "Covers"))
        c.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: c)
    }()
    /// Google's picture addresses end in the size: the size wanted is asked for.
    nonisolated static func address(_ url: String, _ px: Int) -> String {
        if let r = url.range(of: #"=w\d+-h\d+"#, options: .regularExpression) {
            return url.replacingCharacters(in: r, with: "=w\(px)-h\(px)")
        }
        return url
    }
    /// An account's own picture.
    func face(_ u: String) -> NSImage? { ready(u, 176) }
    func load(face u: String) async -> NSImage? { await load(u, 176) }
    /// The middle square of a picture, at most 1500 points, as a JPEG.
    nonisolated static func square(_ file: URL) -> Data? { (try? Data(contentsOf: file)).flatMap(square(data:)) }
    nonisolated static func square(data: Data) -> Data? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil),
            let i = CGImageSourceCreateThumbnailAtIndex(
                s, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3000,
                ] as CFDictionary)
        else { return nil }
        let n = min(i.width, i.height)
        let side = min(1500, n)
        guard let c = i.cropping(to: CGRect(x: (i.width - n) / 2, y: (i.height - n) / 2, width: n, height: n)),
            let x = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        x.interpolationQuality = .high
        x.setFillColor(.white)
        x.fill(CGRect(x: 0, y: 0, width: side, height: side))
        x.draw(c, in: CGRect(x: 0, y: 0, width: side, height: side))
        let out = NSMutableData()
        guard let done = x.makeImage(), let d = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(d, done, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
    func ready(_ url: String?, _ px: Int) -> NSImage? {
        url.flatMap { memory.object(forKey: Self.address($0, px) as NSString) }
    }
    func load(_ url: String?, _ px: Int) async -> NSImage? {
        guard let url else { return nil }
        let a = Self.address(url, px)
        if let i = memory.object(forKey: a as NSString) { return i }
        if let j = jobs[a] { return await j.value }
        let j = Task { [net] () -> NSImage? in
            guard let u = URL(string: a), let (d, _) = try? await net.data(from: u) else { return nil }
            return NSImage(data: d)
        }
        jobs[a] = j
        let i = await j.value
        jobs[a] = nil
        if let i { memory.setObject(i, forKey: a as NSString) }
        return i
    }
}

/// The addresses in a text.
@MainActor func links(in s: String) -> [(NSRange, URL)] {
    (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?.matches(
        in: s, range: NSRange(s.startIndex..., in: s)
    ).compactMap { m in m.url.map { (m.range, $0) } } ?? []
}
