import SwiftUI
import Observation

/// The playlists of every account, what the window shows, and the changes that are made.
@MainActor @Observable final class Library {
    var playlists: [Playlist] = [] { didSet { index() } }
    /// The accounts in the order of the sidebar; one Google has signed out stands there until it is signed in anew or
    /// taken away.
    var people = Person.cards
    var signed = Set(Person.all.filter { Session.read($0) != nil })
    var active: Person? {
        didSet {
            settings.set(active?.id, forKey: "active")
            if active != oldValue { index() }
        }
    }  // whose name everything is done in: whose list was opened last
    var has: [Person: Has] = [:]
    var hidden = Set(settings.stringArray(forKey: "hidden") ?? []) {
        didSet { settings.set(hidden.sorted(), forKey: "hidden") }
    }  // rows taken out of the sidebar
    var leaving: Person?  // asked whether to sign it out
    /// The window is closed, or gives its place to the small player: nothing marked in it is seen, so nothing is done
    /// with it.
    var away = false
    var unloading: [Track] = []  // asked whether to delete these from what was uploaded
    var fault: String?  // why the playlists could not be brought up to date
    var notice: String?  // a change YouTube did not take
    let nav: Nav
    var kept: [String] = []  // the playlists looked at: their lists stay where they were scrolled to
    // the picked songs, each screen's own: they are there again on coming back
    var marks: [Screen: Set<String>] = [:]
    var picked: Set<String> {
        get { marks[screen] ?? [] }
        set { marks[screen] = newValue.isEmpty ? nil : newValue }
    }
    func picked(_ s: Screen) -> Set<String> { marks[s] ?? [] }
    var called = 0  // counts up: a page was asked for, the one that is there too
    var naming: String?  // the playlist whose name is being typed in the sidebar; «» is one not made yet
    var doomed: Playlist?  // asked whether to delete it
    // by the playlist's id; «artist» for the pages of artists; «search» lives as long as the words
    var sorts: [String: Sort] = [:]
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

    var query = "" { didSet { if query != oldValue { lookUp() } } }
    var finds: [Screen: Find] = [:]
    var sheets: [String: Sheet] = [:]
    func find(_ s: Screen) -> Find { finds[s] ?? Find() }
    func sheet(_ a: Artist) -> Sheet { sheets[a.id ?? a.name] ?? Sheet() }
    // a song, by its name and by its video -> the playlists it stands in
    private(set) var homes: [String: [String]] = [:]
    @ObservationIgnored var refreshing: Task<Void, Never>?
    @ObservationIgnored var wanted: Bool?  // asked for while one goes on; true: by a press
    // accounts just signed in: their playlists stand there, their songs are on the way
    var filling: Set<Person> = []
    let changes = Changes()
    // The search field follows the screen, not the other way round: while it is set so, nothing is looked for.
    @ObservationIgnored var hush = false
    @ObservationIgnored var typed = 0  // how long the words in the field were: a paste comes all at once
    @ObservationIgnored var paged: [DiscPage]?  // the pages kept on the disk, read once
    @ObservationIgnored var waiting: [Track] = []  // songs that wait for the name of their new playlist
    @ObservationIgnored var closing = false  // the window is gone: what failed is told by the one who closes
    // the playlists as YouTube is known to have them: what is kept on the disk, and what a failure goes back to
    @ObservationIgnored var sure: [Playlist] = []
    @ObservationIgnored var told: Set<String> = []
    @ObservationIgnored var changed = Date.distantPast
    @ObservationIgnored var added: Set<String> = []  // places of songs added and not yet saved to the library
    @ObservationIgnored var order: [String] = []  // one's own order of the playlists
    // our stand-in id of a new place -> the one YouTube gave it
    @ObservationIgnored var real: [String: String] = [:]
    @ObservationIgnored var refreshed = Date.distantPast
    @ObservationIgnored var whole2 = Date.distantPast  // when the long lists were last read to their end
    var feeds: [Person: Front] = [:]
    var sleeves: [Disc: Sleeve] = [:]
    var unders: [String: Under] = [:]
    /// Likes and dislikes known of songs, by account and song; what Liked Music holds is known without it.
    var ratings: [String: Liking] = [:]
    let sung = Sung()
    var likedNow: Set<String> = []
    enum Shelved: String, CaseIterable {
        case title = "Title"
        case artist = "Artist"
        case newest = "Newest"
        case oldest = "Oldest"
    }
    var shelved = settings.string(forKey: "albums").flatMap(Shelved.init) ?? .title {
        didSet { settings.set(shelved.rawValue, forKey: "albums") }
    }
    var side: Side? = settings.string(forKey: "side").flatMap(Side.init) {
        didSet { settings.set(side?.rawValue, forKey: "side") }
    }  // what stands beside the list: the queue or the words
    var reach = Reach.all {
        didSet {
            if reach != oldValue {
                if oldValue == .here { sift = [] }
                lookUp()
            }
        }
    }
    /// The words by which what is shown is sifted.
    var sift: [String] = []
    @ObservationIgnored let facts = Facts()
    /// One for the whole app. Not through SwiftUI's environment: it does not reach the cells of a Table (a crash in
    /// search, 2026-12-25).
    static let shared = Library(Player())
    static var first: Library { shared }  // the shared part's name for it: here there is one window
    let undo = UndoManager()
    let player: Player

    let file = AppFolder.url.appending(path: "library.json")
    let stateFile = AppFolder.url.appending(path: "state.json")
    let hasFile = AppFolder.url.appending(path: "sections.json")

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
        var line: Queue.Kept?
        var queue: [Track]?  // what 0.1 kept of it: only what was queued by hand
        var from: Source?
        var songs: [Track]?
        var kept: Queue.Kept { line ?? Queue.Kept(queued: queue ?? []) }
    }  // a new field is optional: without it an older file would not be read at all

    init(_ p: Player) {
        player = p
        nav = Nav(.nowhere)
        nav.lib = self
        let s = Disk.read(State.self, stateFile) ?? State()
        sorts = s.sorts
        order = s.order
        added = s.added
        // The last known playlists are there at once; the fresh ones come in behind them.
        if let l = Disk.read([Playlist].self, file) {
            sure = l.map {
                var p = $0
                p.who = p.who ?? Person.all.first
                return p
            }.filter { p in Person.all.contains { $0 == p.who } }
            playlists = dressed(sure)
            index()
        }
        if let h = Disk.read([String: Has].self, hasFile) {
            has = Dictionary(uniqueKeysWithValues: h.map { (Person($0.key), $0.value) })
        }
        active =
            settings.string(forKey: "active").flatMap { i in Person.all.first { $0.id == i } }
            ?? Person.all.first
        index()
        nav.begin(fresh)
        player.start(s.shuffle, s.again.flatMap(Again.init) ?? .off)
        player.rounds = s.rounds ?? Rounds()
        if let t = s.song, let id = s.list, let mine = playlist(id)?.tracks.first(where: { $0.id == t.id }) {
            player.restore(mine, songs(id), .playlist(id), at: s.seconds, s.kept)
        } else if let t = s.song, let from = s.from, let l = s.songs, l.contains(where: { $0.id == t.id }) {
            player.restore(t, l, from, at: s.seconds, s.kept)
        }
        changes.halts = { ($0 as? Fault)?.hopeless == true }
        changes.done = { [weak self] in self?.arrived(failed: $0) }
        player.changed = { [weak self] in self?.remember() }
        player.moved = { [weak self] in self?.rememberSoon() }
        player.journal.full = { [weak self] in self?.whole != nil }
        player.journal.named = { [weak self] s in
            switch s {
            case .playlist(let id): .init(kind: "playlist", id: id, title: self?.playlist(id)?.title)
            case .artist(let a): .init(kind: "artist", id: a, title: self?.sheets[a]?.page?.artist.name)
            case .search(let q): .init(kind: "search", id: nil, title: q)
            case .offered(let id): .init(kind: "suggestions", id: id, title: self?.playlist(id)?.title)
            case .disc(let id):
                .init(
                    kind: id.hasPrefix("MPRE") ? "album" : id.hasPrefix("MPSP") ? "podcast" : "playlist", id: id,
                    title: self?.sleeves.keys.first { $0.id == id }?.title)
            case .row(let r): .init(kind: "home", id: nil, title: r)
            case .files: .init(kind: "downloads")
            }
        }
        player.whose = { [weak self] in self?.active }
        player.remembers = { [weak self] in self.flatMap { s in s.singer.flatMap { s.has[$0]?.records } } == true }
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
    func tell(_ s: String) { notice = notice.map { $0 + "\n" + s } ?? s }
    /// At most once a second: a held arrow key is thirty leaps in one.
    private func rememberSoon() {
        guard remembering == nil else { return }
        remembering = Task {
            try? await Task.sleep(for: .seconds(1))
            remembering = nil
            remember()
        }
    }
    @ObservationIgnored private var remembering: Task<Void, Never>?
    func remember() {
        var s = State(
            sorts: sorts, order: order, added: added, shuffle: player.shuffle, rounds: player.rounds,
            again: player.again.rawValue)
        // a search and a page of an album forget theirs
        s.sorts = s.sorts.filter { k, _ in k == "artist" || k == "downloads" || playlist(k) != nil }
        if let from = player.source, let (t, at) = player.mark {
            s.song = t
            s.seconds = at
            s.line = player.line.kept(player.current)
            // An album's or an artist's songs are not in the library's own file: they go along, as many as are ever
            // heard of them.
            if case .playlist(let id) = from {
                s.list = id
            } else {
                s.from = from
                s.songs = Array(player.laidOut.prefix(500))
            }
        }
        Disk.write(s, stateFile)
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
    func rows(_ p: Person) -> [Playlist] { playlists.filter { $0.who == p && !$0.isLiked && !$0.isUploads } }

    func playlist(_ id: String) -> Playlist? { playlists.first { $0.id == id } }
    func index() {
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

    var changing: Bool { changes.count > 0 }
    var busy: Bool { changing || refreshing != nil }
}
