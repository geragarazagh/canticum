import Foundation
// YouTube Music as this app needs it. An account's own things and the sound go through its sign-in; search, albums and
// artists as a guest, so that an account is touched as little as may be.

/// Where the app keeps what it knows; a check gives a folder of its own, so that it never touches the real library.
enum AppFolder {
    static let id = "com.geragaraza.canticum", name = "Canticum", site = "YouTube Music"
    static let test = ProcessInfo.processInfo.environment["CANTICUM_HOME"].map { URL(filePath: $0) }
    static let url: URL = {
        let u = test ?? URL.applicationSupportDirectory.appending(path: name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
}

struct Artist: Codable, Hashable, Sendable {
    var name: String
    var id: String?
}
struct Track: Codable, Hashable, Identifiable, Sendable {
    var video: String
    var list: String?  // the playlist it was read from
    var entry: String?  // its place there (setVideoId): the same song may stand in a list twice
    var title: String
    var artists: [Artist]
    var seconds: Int
    var art: String?
    var saveToken: String?  // present while the song is not in the library
    var album: String?
    var albumID: String?
    var released: String?  // «1979-07-27», or the year alone where YouTube gives no day
    var plays: Int?  // as YouTube Music counts them: every version of the song together
    var number: Int?  // its place on its album, where it was read from one
    var explicit: Bool?  // as YouTube Music marks it
    var episode: Episode?  // it is one of a podcast; `album` is then the podcast
    var upload: String?  // one's own, brought to YouTube Music by hand: the number it is deleted by
    // YouTube repeats the same place numbers in different playlists (seen 2026-12-25), so a place is known by both.
    var id: String { entry.map { (list ?? "") + "/" + $0 } ?? video }
    var artist: String { artists.map(\.name).joined(separator: ", ") }
    var time: String { clock(seconds) }
    var year: String { String((released ?? "").prefix(4)) }
    /// Of an episode: «Dec 20», of another year «Dec 20, 2025».
    var day: String {
        guard let r = released, let d = try? Date(r, strategy: .iso8601.year().month().day()) else { return "" }
        let s = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: gregorian, timeZone: .gmt)
            .month(.abbreviated).day()
        return d.formatted(year == String(gregorian.component(.year, from: .now)) ? s : s.year())
    }
    /// The same song in another upload (Numb of the single and of the album): the library knows it by its name and
    /// first artist.
    var name: String { (title + "\n" + (artists.first?.name ?? "")).lowercased() }
}
/// What an episode of a podcast has besides a song. `part`: how much of it was listened to, 0 to 1; YouTube tells it to
/// an account whose history is on.
struct Episode: Codable, Hashable, Sendable {
    var text = "", part: Double?
    var over: Bool { part ?? 0 > 0.95 }
}
/// A playlist in an account's library: one it made, one of somebody else it keeps, or its Liked Music.
struct Playlist: Codable, Hashable, Identifiable, Sendable {
    var id: String, title: String, art: String?, tracks: [Track]
    var who: Person?  // whose library it is in
    // made by that account: only such a one can be changed. A file of 0.18 has only such, and says nothing
    var own: Bool?
    var privacy: String?  // PRIVATE, UNLISTED, PUBLIC
    var size: String?  // how long it is, in YouTube's words
    /// YouTube calls everybody's Liked Music «LM»; here two accounts may stand side by side.
    static func liked(_ p: Person) -> String { "LM-" + p.id }
    /// A playlist of somebody else's may be kept by two accounts, so it goes under both names.
    static func kept(_ id: String, _ p: Person) -> String { id + "@" + p.id }
    static func real(_ id: String) -> String { id.hasPrefix("LM-") ? "LM" : String(id.prefix { $0 != "@" }) }
    /// The songs an account has brought to YouTube Music itself. It is no playlist there, but behaves as one here.
    static func uploads(_ p: Person) -> String { "MLPT-" + p.id }
    var isUploads: Bool { id.hasPrefix("MLPT-") }
    var isLiked: Bool { id.hasPrefix("LM-") }
    var mine: Bool { own != false && !isLiked && !isUploads }
    var takes: Bool { own != false || isLiked }  // songs can be put into it and taken out
}
/// An album, or a playlist of somebody else's: what stands as a cover and opens as a page. One is known by its address
/// alone.
struct Disc: Codable, Hashable, Identifiable, Sendable {
    var id: String  // MPREb… an album, VL… a playlist, MPSP… a podcast
    var title: String
    var sub = ""  // the line under it: whose, of what year
    var art: String?
    var list: String?  // its songs as a playlist: by that one it is saved
    var isAlbum: Bool { id.hasPrefix("MPRE") }
    var isShow: Bool { id.hasPrefix("MPSP") }
    /// YouTube's own two lists of episodes, an account's: the new ones, and those put aside.
    var isAuto: Bool { id == "VLRDPN" || id == "VLSE" }
    /// It holds episodes, not songs.
    var isCast: Bool { isShow || isAuto }
    /// Its number as a playlist.
    var bare: String { String(id.dropFirst(isShow ? 4 : 2)) }
    /// «Single • Artist • 2020», the first and the last word not always there.
    private var words: [String] { sub.components(separatedBy: " • ") }
    var year: Int? { words.last.flatMap { $0.count == 4 ? Int($0) : nil } }
    var whose: String {
        words.first { !["Album", "Single", "EP"].contains($0) && ($0.count != 4 || Int($0) == nil) } ?? ""
    }
    static func == (a: Disc, b: Disc) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}
/// What was taken for a playlist is a podcast.
struct Podcast: Error {}
struct DiscPage: Codable, Sendable {
    var disc: Disc, artists: [Artist] = [], line = "", length = "", text = "", songs: [Track] = [], next: String? = nil
    var more: String? = nil  // of a podcast: the key to its next twenty episodes
}
/// An artist as a round picture: in a row of Home, or among those an account follows.
struct Star: Codable, Hashable, Identifiable, Sendable {
    var artist: Artist, art: String?, sub = ""
    var id: String { artist.id ?? artist.name }
}
enum Tile: Hashable, Identifiable, Sendable {
    case disc(Disc)
    case star(Star)
    case song(Track)
    var id: String {
        switch self {
        case .disc(let d): d.id
        case .star(let s): s.id
        case .song(let t): t.video
        }
    }
}
/// One row of Home.
struct Row: Identifiable, Sendable {
    let id = UUID()
    var title: String, over = "", tiles: [Tile]
    var songs: [Track] { tiles.compactMap { if case .song(let t) = $0 { t } else { nil } } }
}
struct Lyrics: Codable, Sendable, Equatable {
    struct Line: Codable, Sendable, Equatable { var text: String, start: Double? = nil }
    var lines: [Line], source: String
    var timed: Bool { lines.contains { $0.start != nil } }
}
enum Liking: String, Codable, Sendable {
    case like, dislike
    case none = "removelike"
}
struct ArtistPage: Sendable {
    var artist: Artist
    var art: String?
    var songs: [Track]
    var more: String?
    var about = About()
    var albums = Discs(), singles = Discs()
    /// The first of them are on the page itself; the rest have an address of their own.
    struct Discs: Sendable { var all: [Disc] = [], more: (id: String, key: String)? }
    var photo: String? { art }
    /// What is told of an artist. The text is Wikipedia's or the artist's own.
    /// `late`: a text in a language that stands after English in the list of those chosen.
    struct About: Sendable { var text = "", late = "", face: String?, audience: String?, names: [String] = [] }
}

/// YouTube's years, whatever calendar the Mac keeps.
let gregorian = Calendar(identifier: .gregorian)
/// «3.4B» as YouTube writes it, and back.
func count(_ s: String) -> Int? {
    guard let m = s.firstMatch(of: #/^([0-9.,]+)([KMB]?)/#), let n = Double(m.1.replacing(",", with: "")) else {
        return nil
    }
    return Int(n * (["K": 1e3, "M": 1e6, "B": 1e9][String(m.2)] ?? 1))
}
func short(_ n: Int) -> String {
    n >= 1_000_000_000
        ? String(format: "%.1fB", Double(n) / 1e9)
        : n >= 10_000_000
            ? "\(n / 1_000_000)M"
            : n >= 1_000_000 ? "\(n / 1_000_000).\(n / 100_000 % 10)M" : n >= 1000 ? "\(n / 1000)K" : "\(n)"
}

extension Fault {
    /// What the next question of the same account would only hear again.
    var hopeless: Bool {
        switch self {
        case .signedOut, .shut: true
        case .offline, .slow, .refused, .changed, .unwell: false
        }
    }
    /// The account or the way to it is broken: that is told on the screen. A lost connection and a single song refused
    /// are not such.
    var grave: Bool {
        switch self {
        case .offline, .slow, .refused, .unwell: false
        case .changed, .signedOut, .shut: true
        }
    }
}

actor YouTube: Wire {
    // Under an account YouTube Music answers with 403 too when the session is dead.
    static let origin = "https://music.youtube.com", out: Set<Int> = [401, 403]
    static let shared = YouTube()
    let net: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        return URLSession(configuration: c)
    }()

    // MARK: sound, through an account alone

    /// What to play: an address, or a list of pieces to be handed to the player as a file; and the gain to YouTube's
    /// own even loudness.
    struct Sound: Sendable {
        var url: URL
        var list: String?
        var gain: Float
        var until: Date
        var kbps: Int
        var file: URL
        var length: Double
    }
    private var sounds: [String: Sound] = [:]
    // the pointer over a row, then the click: one question to YouTube
    private var asking: [String: Task<Sound, Error>] = [:]
    var solvers: [String: Task<Solver, Error>] = [:], receipts: [Person: Receipt] = [:]
    /// Whose list is being listened to: that account is asked first.
    private var voice: Person?
    func speak(as p: Person?) { voice = p }
    /// Accounts whose songs come in 256 kbps, and those that have to go the way of a television (`own`).
    private var rich: Set<Person> = [], shut: Set<Person> = []
    // songs an account gave in 128: after three it is taken for one without Premium
    private var plain: [Person: Int] = [:]

    /// The best the accounts give: AAC at 256 kbps with Premium, else 128. With no account signed in there is no sound:
    /// it never goes on in a guest's name.
    func sound(_ video: String, fresh: Bool = false) async throws -> Sound {
        if !fresh, let s = sounds[video], s.until > .now { return s }
        if !fresh, let a = asking[video] { return try await a.value }
        let a = Task {
            do { return try await within(20) { try await self.best(video, fresh: fresh) } } catch is Late {
                throw Fault.slow
            }
        }
        asking[video] = a
        defer { if asking[video] == a { asking[video] = nil } }
        let s = try await a.value
        sounds[video] = s
        return s
    }
    private func best(_ video: String, fresh: Bool) async throws -> Sound {
        let all = Person.all.filter { Session.read($0) != nil }
        // The one known for 256 first, then the one whose list it is.
        let turn = all.enumerated().sorted { a, b in
            func n(_ p: Person) -> Int { (rich.contains(p) ? 0 : 2) + (p == voice ? 0 : 1) }
            return (n(a.element), a.offset) < (n(b.element), b.offset)
        }.map(\.element)
        guard !turn.isEmpty else { throw Fault.signedOut(Person.all.first) }
        var have: Sound?
        var why: Error?
        for p in turn where have == nil || plain[p, default: 0] < 3 {
            do {
                let s = try await own(video, p, fresh: fresh)
                if s.kbps > 200 {
                    rich.insert(p)
                    return s
                }
                plain[p, default: 0] += 1
                have = have ?? s
                if rich.contains(p) { break }  // it is the song that has no 256, not the account
            } catch let e {
                if e is CancellationError { throw e }
                why = why ?? e
            }
        }
        if let have { return have }
        throw why ?? Fault.odd()
    }

    private func own(_ video: String, _ p: Person, fresh: Bool) async throws -> Sound {
        if shut.contains(p) { return try await own(video, p, telly: true, fresh: fresh) }
        // To the site's own client an account without Premium is given addresses whose pieces are refused (403: they
        // want a key only the page makes);
        // asked as YouTube's app for televisions the same account gets the same file.
        do { return try await own(video, p, telly: false, fresh: fresh) } catch Refused.piece where !rich.contains(p) {
            let s = try await own(video, p, telly: true, fresh: fresh)
            shut.insert(p)
            return s
        }
    }
    /// The second way alone, for the check: an account with Premium never goes it.
    func telly(_ video: String, _ p: Person) async throws -> Sound {
        try await own(video, p, telly: true, fresh: false)
    }
    private enum Refused: Error { case piece }
    private func own(_ video: String, _ p: Person, telly: Bool, fresh: Bool) async throws -> Sound {
        let solver = try await self.solver(telly ? "player_ias_tcl" : "player_ias", fresh: fresh)
        let ask = Self.asking(video, solver)
        let j =
            try await telly
            ? post("player", ask, client: Self.telly, headers: ["User-Agent": Self.cobalt], who: p, at: Self.www)
            : music("player", ask, who: p)
        guard j["playabilityStatus"]["status"].string == "OK" else {
            throw Fault.refused(j["playabilityStatus"]["reason"].string ?? "YouTube does not play this song.")
        }
        // 141 is AAC at 256 kbps, 140 at 128; the Opus ones AVFoundation does not take.
        let all = j["streamingData"]["adaptiveFormats"].array
        let tag = { (n: Int) in all.first { ($0["itag"].v as? NSNumber)?.intValue == n } }
        guard let f = tag(141) ?? tag(140) else { throw Fault.odd() }
        let num = { (k: String, e: String) in f[k][e].string.flatMap { Int($0) } }
        guard let url = try await open(f, solver), let head = num("initRange", "end"),
            let a = num("indexRange", "start"),
            let b = num("indexRange", "end")
        else { throw Fault.odd() }
        var r = URLRequest(url: url)
        r.setValue("bytes=\(a)-\(b)", forHTTPHeaderField: "Range")
        // The index is read here, so a wrong answer to a puzzle (403) is known now and not when the song's turn comes.
        let d: Data
        let resp: URLResponse
        do { (d, resp) = try await net.data(for: r) } catch let e as URLError {
            throw e.code == .cancelled ? CancellationError() : Fault.offline
        }
        let code = (resp as? HTTPURLResponse)?.statusCode
        if code == 403, !telly, tag(141) == nil, !rich.contains(p) { throw Refused.piece }
        guard code == 206, let (list, length) = Pieces.list(url, head: head + 1, index: d, after: b + 1) else {
            throw Fault.odd()
        }
        return Sound(
            url: URL(string: "canticum://\(video).m3u8")!, list: list, gain: gain(j), until: .now + life(j),
            kbps: ((f["bitrate"].v as? NSNumber)?.intValue ?? 0) / 1000, file: url, length: length)
    }
    private func gain(_ j: J) -> Float {
        let level = j["playerConfig"]["audioConfig"]
        let loud =
            ((level["trackAbsoluteLoudnessLkfs"].v as? NSNumber)?.doubleValue ?? -14)
            - ((level["loudnessTargetLkfs"].v as? NSNumber)?.doubleValue ?? -14)
        return Float(min(1, pow(10, -loud / 20)))
    }
    private func life(_ j: J) -> Double { (Double(j["streamingData"]["expiresInSeconds"].string ?? "") ?? 3600) - 600 }

    /// Asked ahead (at the start, under the pointer), so that a click has less to wait for. A failure is nobody's news
    /// yet.
    func warm(_ video: String? = nil) async {
        if let video { _ = try? await sound(video) } else { _ = try? await solver("player_ias") }
    }
    /// After a sign-in or a sign-out: what was got with the old one is forgotten.
    func renew() {
        sounds = [:]
        receipts = [:]
        rich = []
        shut = []
        plain = [:]
    }

    // MARK: asking

    /// The country and the language of what YouTube tells: the Mac's own country, for its Home and what may be played
    /// there.
    private static let land = Locale.current.region.map(\.identifier).flatMap { $0.count == 2 ? $0 : nil } ?? "US"
    private func music(
        _ end: String, _ body: [String: Any], who: Person? = nil, change: Bool = false, hl: String = "en"
    ) async throws -> J {
        #if CHECK
            if who != nil, let j = Stub.answer(end, body) { return j }
        #endif
        let client: [String: Any] = [
            "clientName": "WEB_REMIX", "clientVersion": "1.\(Self.day).01.00", "gl": Self.land, "hl": hl,
        ]
        guard who == nil, !change else { return try await post(end, body, client: client, who: who, change: change) }
        // The guest has asked too much for a while: an account that is here is still answered, and he is let alone.
        if shutAt < .now - 600 {
            do { return try await post(end, body, client: client, who: nil, change: false) } catch Fault.shut {
                shutAt = .now
            }
        }
        for p in Person.all where Session.read(p) != nil {
            do { return try await post(end, body, client: client, who: p, change: false) } catch Fault.signedOut {}
        }
        throw Fault.shut
    }
    private var shutAt = Date.distantPast
    func ask(_ end: String, _ body: [String: Any], _ who: Person) async throws -> J {
        try await music(end, body, who: who)
    }

    // MARK: what is known about a song: its release and how often it is played

    /// A question to the ordinary YouTube, as a guest.
    private func ordinary(_ end: String, _ body: [String: Any]) throws -> URLRequest {
        let client = ["clientName": "WEB", "clientVersion": "2.20261201.00.00", "hl": "en", "gl": "US"]
        return try request(end, body, client: client, at: Self.www)
    }
    private func web(_ end: String, _ body: [String: Any]) async throws -> J {
        try J(data: await send(ordinary(end, body)))
    }
    /// The day of release from the description YouTube writes itself, or the year of its ℗ line. No account.
    func release(_ video: String) async throws -> String? {
        let s = String(decoding: try await send(ordinary("next", ["videoId": video])), as: UTF8.self)
        return s.firstMatch(of: #/Released on: ([0-9]{4}-[0-9]{2}-[0-9]{2})/#).map { String($0.1) }
            ?? s.firstMatch(of: #/℗ ([0-9]{4})/#).map { String($0.1) }
    }
    /// An album's year and the plays of its songs, by video and by title (a playlist may hold another upload of the
    /// same song).
    func album(_ id: String) async throws -> (year: String?, plays: [String: Int]) {
        let j = try await music("browse", ["browseId": id])
        var plays: [String: Int] = [:]
        for r in j.all("musicResponsiveListItemRenderer") {
            if let t = track(r), let n = t.plays {
                plays[t.video] = n
                plays[t.title.lowercased()] = n
            }
        }
        return (
            j.all("musicResponsiveHeaderRenderer").first?["subtitle"].text.firstMatch(of: #/[0-9]{4}/#).map {
                String($0.0)
            }, plays
        )
    }

    /// An account's playlists, without their songs: Liked Music first, then those it made and those of others it keeps.
    func playlists(_ who: Person) async throws -> [Playlist] {
        let j = try await music("browse", ["browseId": "FEmusic_liked_playlists"], who: who)
        guard let grid = j.all("gridRenderer").first else { throw Fault.odd() }
        var out: [Playlist] = []
        var items = grid["items"].array
        var next = grid["continuations"][0]["nextContinuationData"]["continuation"].string
        while true {
            out += items.compactMap { i in
                let t = i["musicTwoRowItemRenderer"]
                let run = t["title"]["runs"][0]
                guard let b = run["navigationEndpoint"]["browseEndpoint"]["browseId"].string, b.hasPrefix("VL"),
                    !Disc(id: b, title: "").isAuto, let name = run["text"].string
                else { return nil }  // episodes of podcasts: they stand on the page of podcasts
                let id = String(b.dropFirst(2))
                let signs = t["menu"].all("iconType").compactMap(\.string)
                let own = signs.contains("DELETE") || signs.contains("EDIT")
                return Playlist(
                    id: id == "LM" ? Playlist.liked(who) : own ? id : Playlist.kept(id, who), title: name,
                    art: art(t["thumbnailRenderer"]), tracks: [], who: who, own: own)
            }
            guard let n = next else { break }
            guard let c = try await music("browse", ["continuation": n], who: who).all("gridContinuation").first
            else { throw Fault.odd() }  // a list cut short must not pass for the whole
            items = c["items"].array
            next = c["continuations"][0]["nextContinuationData"]["continuation"].string
        }
        // Everybody's list has Liked Music at least.
        if out.isEmpty, !grid["items"].array.isEmpty { throw Fault.odd() }
        if !out.contains(where: \.isLiked) {
            out.insert(
                Playlist(id: Playlist.liked(who), title: "Liked Music", art: nil, tracks: [], who: who, own: false),
                at: 0)
        }
        return out
    }

    /// `known`: what a long list held last time, `size`: the line under its name then («2,535 songs • 160 hours»). If
    /// neither that nor its first page has changed, it is taken to be the same: a few thousand likes are not read anew
    /// every time the app comes to the front. `head` hears what the playlist says of itself.
    func tracks(
        of list: String, who: Person?, known: [Track] = [], size: String? = nil,
        head: (@Sendable (J) async -> Void)? = nil, part: (@Sendable ([Track]) async -> Void)? = nil
    ) async throws -> [Track] {
        var j = try await music("browse", ["browseId": "VL" + Playlist.real(list)], who: who)
        await head?(j)
        let first = j
        guard let shelf = j.all("musicPlaylistShelfRenderer").first else {
            if j.all("musicResponsiveHeaderRenderer").isEmpty { throw Fault.odd() }
            return []  // an empty playlist has a head and no shelf
        }
        var out: [Track] = []
        var items = shelf["contents"].array
        while true {
            let read = items.compactMap { track($0["musicResponsiveListItemRenderer"]) }
            // Rows are there and not one is a song: they have another form now, the playlist is not empty.
            if read.isEmpty, items.contains(where: { !$0["continuationItemRenderer"].there }) { throw Fault.odd() }
            out += read.map {
                var t = $0
                t.list = list
                return t
            }
            if known.count > 300, let size, size == Self.size(first), out.count < known.count,
                out.map(\.id) == known.prefix(out.count).map(\.id)
            {
                return known
            }
            await part?(out)
            guard let next = items.last?.all("continuationCommand").first?["token"].string else { return out }
            j = try await music("browse", ["continuation": next], who: who)
            items = j.all("continuationItems").first?.array ?? []
            if items.isEmpty { throw Fault.odd() }  // a list cut short must not pass for the whole
        }
    }
    /// Who may see a playlist of one's own, as its page says it.
    static func privacy(_ j: J) -> String? { j.all("musicPlaylistEditHeaderRenderer").first?["privacy"].string }

    static func size(_ j: J) -> String? { j.all("musicResponsiveHeaderRenderer").first?["secondSubtitle"].text }

    // MARK: albums and artists

    /// Every page of a grid of covers.
    private func grid(_ body: [String: Any], who: Person?) async throws -> [J] {
        var j = try await music("browse", body, who: who)
        var out: [J] = []
        while true {
            let g = j.all("gridRenderer").first ?? j.all("gridContinuation").first
            guard let g else {
                if out.isEmpty { return out }  // nothing is saved: the page has no grid
                throw Fault.odd()
            }
            out += g["items"].array
            guard let n = g["continuations"][0]["nextContinuationData"]["continuation"].string else { return out }
            j = try await music("browse", ["continuation": n], who: who)
        }
    }
    func albums(_ who: Person) async throws -> [Disc] {
        try await grid(["browseId": "FEmusic_liked_albums"], who: who).compactMap {
            if case .disc(var d) = tile($0) {
                d.sub = d.sub.replacing(#/^Album • /#, with: "")
                return d
            } else {
                return nil
            }
        }
    }  // among albums it says nothing; a single and an EP say so
    /// The podcasts an account follows; before them YouTube's own lists of new episodes and of those put aside, if there
    /// is anything in them.
    func shows(_ who: Person) async throws -> [Disc] {
        try await grid(["browseId": "FEmusic_library_non_music_audio_list"], who: who).compactMap { x in
            let r = x["musicTwoRowItemRenderer"]
            guard let id = r["title"]["runs"][0]["navigationEndpoint"]["browseEndpoint"]["browseId"].string else {
                return nil  // «Add podcast»
            }
            let d = Disc(id: id, title: r["title"].text, sub: r["subtitle"].text, art: art(r["thumbnailRenderer"]))
            guard d.isCast else { return nil }
            return Disc(id: id, title: d.title, sub: d.sub, art: d.art, list: d.bare)
        }
    }
    /// The songs an account has uploaded, the last first.
    func uploads(_ who: Person) async throws -> [Track] {
        var j = try await music("browse", ["browseId": "FEmusic_library_privately_owned_tracks"], who: who)
        var out: [Track] = []
        var shelf = j.all("musicShelfRenderer").first
        // Without any the page says so in words.
        if shelf == nil, j.all("sectionListRenderer").isEmpty { throw Fault.odd() }
        while let s = shelf {
            out += s["contents"].array.compactMap {
                let r = $0["musicResponsiveListItemRenderer"]
                guard var t = track(r) else { return nil }
                // Its artist and album have pages of their own kind, not shown here.
                t.artists = t.artists.map { Artist(name: $0.name) }
                t.album = column(r, 2).text.isEmpty ? nil : column(r, 2).text
                t.upload = r.all("musicDeletePrivatelyOwnedEntityCommand").first?["entityId"].string
                t.list = Playlist.uploads(who)
                t.entry = nil
                return t
            }
            guard let n = s["continuations"][0]["nextContinuationData"]["continuation"].string else { break }
            j = try await music("browse", ["continuation": n], who: who)
            shelf = j.all("musicShelfContinuation").first
        }
        return out
    }
    func unload(_ entity: String, _ who: Person) async throws {
        _ = try await music("music/delete_privately_owned_entity", ["entityId": entity], who: who, change: true)
    }
    /// The artists an account is subscribed to.
    func stars(_ who: Person) async throws -> [Star] {
        var j = try await music("browse", ["browseId": "FEmusic_library_corpus_artists"], who: who)
        var out: [Star] = []
        var shelf = j.all("musicShelfRenderer").first
        while let s = shelf {
            out += s["contents"].array.compactMap { star($0["musicResponsiveListItemRenderer"]) }
            guard let n = s["continuations"][0]["nextContinuationData"]["continuation"].string else { break }
            j = try await music("browse", ["continuation": n], who: who)
            shelf = j.all("musicShelfContinuation").first
        }
        return out
    }
    func discography(_ m: (id: String, key: String)) async throws -> [Disc] {
        try await grid(["browseId": m.id, "params": m.key], who: nil).compactMap {
            if case .disc(let d) = tile($0) { d } else { nil }
        }
    }

    /// An album with its songs, or a playlist of somebody else's, its first page; the rest: `tracks(of:)`. `who`: an
    /// account that keeps it, for what a guest is not shown.
    func disc(_ d: Disc, who: Person? = nil) async throws -> DiscPage {
        let j = try await music("browse", ["browseId": d.id], who: who)
        // A link to a podcast is written as one to a playlist, and that page has no head: the podcast has its own.
        if !d.isAlbum, !d.isCast, j.all("browseId").contains(where: { $0.string == "MPSP" + d.bare }) {
            throw Podcast()
        }
        guard let h = j.all("musicResponsiveHeaderRenderer").first else { throw Fault.odd() }
        var p = DiscPage(disc: d)
        p.disc.title = h["title"].text
        p.disc.art = art(h["thumbnail"]) ?? d.art
        p.disc.list =
            d.isAlbum
            ? h.all("playlistId").compactMap(\.string).first { $0.hasPrefix("OLAK") } : d.bare
        p.artists = names(h["straplineTextOne"].runs)
        if p.artists.isEmpty, let n = h["facepile"]["avatarStackViewModel"]["text"]["content"].string {
            p.artists = [Artist(name: n)]
        }
        p.line = h["subtitle"].text
        p.length = h["secondSubtitle"].text
        p.text = h["description"].all("description").first?.text ?? ""
        if d.isCast {
            guard let s = j.all("musicShelfRenderer").first ?? j.all("musicPlaylistShelfRenderer").first else {
                return p
            }
            p.songs = cast(s["contents"].array, of: d.isShow ? p.disc : nil, by: p.artists)
            p.more = Self.next(s) ?? s["contents"].array.last?.all("continuationCommand").first?["token"].string
        } else if let s = j.all(d.isAlbum ? "musicShelfRenderer" : "musicPlaylistShelfRenderer").first {
            p.songs = s["contents"].array.compactMap { track($0["musicResponsiveListItemRenderer"]) }.enumerated().map {
                i, t in
                var t = t
                t.entry = nil
                if d.isAlbum {
                    t.art = p.disc.art
                    t.album = p.disc.title
                    t.albumID = d.id
                    t.number = i + 1
                    if t.artists.isEmpty { t.artists = p.artists }
                    t.released = p.line.firstMatch(of: #/[0-9]{4}/#).map { String($0.0) }
                }
                return t
            }
            if s["contents"].array.last?.all("continuationCommand").isEmpty == false { p.next = p.disc.list }
        }
        return p
    }

    // MARK: podcasts

    func episodes(_ key: String, of p: DiscPage, who: Person?) async throws -> (songs: [Track], more: String?) {
        let j = try await music("browse", ["continuation": key], who: who)
        // Both forms YouTube Music has for a further page: a shelf's and a playlist's.
        let s = j.all("musicShelfContinuation").first
        let rows = s?["contents"].array ?? j.all("continuationItems").first?.array ?? []
        return (  // none: a list of just so many pages promises one more, and it is empty
            cast(rows, of: p.disc.isShow ? p.disc : nil, by: p.artists),
            s.flatMap(Self.next) ?? rows.last?.all("continuationCommand").first?["token"].string
        )
    }
    /// The episodes of a shelf. `show`: the podcast whose page it is; else each says its own.
    private func cast(_ rows: [J], of show: Disc?, by who: [Artist]) -> [Track] {
        rows.compactMap { x -> Track? in
            let e = x["musicMultiRowListItemRenderer"]
            if e.there {
                guard let v = e["onTap"]["watchEndpoint"]["videoId"].string else { return nil }
                let words = e["subtitle"].runs.compactMap { $0["text"].string }
                let own = e["menu"].all("browseId").compactMap(\.string).first { $0.hasPrefix("MPSP") }
                let long = e["playbackProgress"]["musicPlaybackProgressRenderer"]
                return Track(
                    video: v, title: e["title"].text,
                    artists: show == nil ? [Artist(name: e["secondTitle"].text)] : who,
                    seconds: Self.long(long["durationText"].text), art: art(e["thumbnail"]),
                    album: show?.title ?? e["secondTitle"].text, albumID: show?.id ?? own,
                    released: words.last.flatMap(Self.day),
                    plays: words.first { $0.hasSuffix(" views") || $0.hasSuffix(" plays") }.flatMap(count),
                    explicit: strong(e["badges"]),
                    episode: Episode(
                        text: e["description"].text.replacing(#/\s+/#, with: " "),
                        part: long["playbackProgressPercentage"].number.flatMap { $0 > 0 ? $0 / 100 : nil }))
            }
            var t = track(x["musicResponsiveListItemRenderer"])  // those put aside come as rows of a playlist
            t?.entry = nil
            return t
        }
    }
    /// «1 hr 49 min» in seconds.
    static func long(_ s: String) -> Int {
        s.matches(of: #/([0-9]+) (hr|min|sec)/#).reduce(0) {
            $0 + (Int($1.1) ?? 0) * (["hr": 3600, "min": 60][String($1.2)] ?? 1)
        }
    }
    /// «5h ago», «3d ago», «Dec 20», «Dec 20, 2025» as «2026-12-20».
    static func day(_ s: String) -> String? {
        // A day written out is that day wherever the Mac stands; «ago» is reckoned by the Mac's own clock.
        func told(_ d: Date, _ z: TimeZone = .gmt) -> String {
            d.formatted(Date.ISO8601FormatStyle(timeZone: z).year().month().day())
        }
        if let m = s.wholeMatch(of: #/([0-9]+) ?(min|mo|m|h|d|w|y)[a-z]* ago/#), let n = Double(m.1) {
            let day = 86400.0
            let units: [String: Double] = ["h": 3600, "d": day, "w": 7 * day, "mo": 30.44 * day, "y": 365.25 * day]
            return told(.now - n * (units[String(m.2)] ?? 0), .current)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .gmt
        f.dateFormat = "MMM d, yyyy"
        if let d = f.date(from: s) { return told(d) }
        let y = gregorian.component(.year, from: .now)
        guard let d = f.date(from: "\(s), \(y)") else { return nil }
        return d > .now + 86400 ? f.date(from: "\(s), \(y - 1)").map { told($0) } : told(d)
    }

    // MARK: under a playlist

    /// What stands under a playlist: first the songs offered, under one's own alone, then, by the key `next`,
    /// playlists like it. `again`: the key to other songs.
    struct Offer: Sendable { var songs: [Track] = [], again: String?, lists: [Disc] = [], next: String? }
    func under(_ list: String, who: Person?) async throws -> Offer {
        let id = list.hasPrefix("VL") ? list : "VL" + Playlist.real(list)
        let j = try await music("browse", ["browseId": id], who: who)
        guard let n = j.all("sectionListRenderer").compactMap(Self.next).first else { return Offer() }
        return try await under(more: n, who: who)
    }
    func under(more key: String, who: Person?) async throws -> Offer {
        let j = try await music("browse", ["continuation": key], who: who)
        // The first time it is a shelf of the page, after «Refresh» the shelf alone.
        let shelf = j.all("musicShelfRenderer").first ?? j.all("musicShelfContinuation").first
        return Offer(
            songs: shelf?["contents"].array.compactMap { track($0["musicResponsiveListItemRenderer"]) } ?? [],
            again: shelf?["continuations"][0]["reloadContinuationData"]["continuation"].string,
            lists: j.all("musicCarouselShelfRenderer").flatMap { $0["contents"].array }.compactMap {
                if case .disc(let d)? = tile($0) { d } else { nil }
            },
            next: j.all("sectionListContinuation").compactMap(Self.next).first)
    }
    private static func next(_ s: J) -> String? {
        s["continuations"][0]["nextContinuationData"]["continuation"].string
    }

    // MARK: Home

    /// The rows of Home and the key to the next ones.
    func home(_ who: Person?, next: String? = nil) async throws -> (rows: [Row], next: String?) {
        let j = try await music("browse", next.map { ["continuation": $0] } ?? ["browseId": "FEmusic_home"], who: who)
        let rows = j.all("musicCarouselShelfRenderer").compactMap { s -> Row? in
            let h = s["header"]["musicCarouselShelfBasicHeaderRenderer"]
            let t = s["contents"].array.compactMap(tile)
            return t.isEmpty ? nil : Row(title: h["title"].text, over: h["strapline"].text, tiles: t)
        }
        return (
            rows,
            (j.all("sectionListRenderer").first ?? j.all("sectionListContinuation").first)?["continuations"][0][
                "nextContinuationData"]["continuation"].string
        )
    }

    // MARK: what has been listened to

    /// Whether YouTube's watch history is on: with it off the page of what was played offers to turn it on.
    func records(_ who: Person) async throws -> Bool {
        let j = try await music("browse", ["browseId": "FEmusic_history"], who: who)
        return j.all("musicNotifierShelfRenderer").isEmpty
    }
    private var reports: [String: (began: URL, went: URL, mark: String)] = [:]
    /// The two addresses the site itself tells: the song has begun; this stretch of it has been heard.
    func report(_ video: String, from: Double, to: Double, _ who: Person) async {
        func ping(_ u: URL, _ q: [String: String]) async {
            guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false),
                let h = try? Self.signed(who, Self.origin)
            else { return }
            c.queryItems =
                (c.queryItems ?? []).filter { q[$0.name] == nil }
                + q.map { URLQueryItem(name: $0.key, value: $0.value) }
            guard let to = c.url, to.host()?.hasSuffix(".youtube.com") == true else { return }
            var r = URLRequest(url: to)
            r.setValue(Self.siteAgent, forHTTPHeaderField: "User-Agent")
            r.setValue(h["Cookie"], forHTTPHeaderField: "Cookie")
            _ = try? await net.data(for: r)
        }
        let n = { (x: Double) in String(format: "%.3f", x) }
        if from == 0 || reports[video] == nil {
            guard
                let t = try? await music(
                    "player", ["videoId": video, "contentCheckOk": true, "racyCheckOk": true], who: who)[
                        "playbackTracking"],
                let a = t["videostatsPlaybackUrl"]["baseUrl"].string.flatMap(URL.init(string:)),
                let b = t["videostatsWatchtimeUrl"]["baseUrl"].string.flatMap(URL.init(string:))
            else { return }
            let mark = String(
                (0..<16).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_".randomElement()!
                })
            reports = [video: (a, b, mark)]  // one song is told of at a time
            await ping(a, ["ver": "2", "c": "WEB_REMIX", "cpn": mark, "cmt": n(from)])
        }
        guard let r = reports[video] else { return }
        await ping(r.went, ["ver": "2", "c": "WEB_REMIX", "cpn": r.mark, "cmt": n(to), "st": n(from), "et": n(to)])
    }

    // MARK: likes, what is kept, what is followed

    func rate(_ video: String, _ l: Liking, _ who: Person) async throws {
        _ = try await music("like/" + l.rawValue, ["target": ["videoId": video]], who: who, change: true)
    }
    /// An album or a playlist of others into the account's library, or out of it.
    func keep(_ list: String, _ on: Bool, _ who: Person) async throws {
        _ = try await music(
            on ? "like/like" : "like/removelike", ["target": ["playlistId": list]], who: who, change: true)
    }
    func follow(_ id: String, _ on: Bool, _ who: Person) async throws {
        _ = try await music(
            "subscription/" + (on ? "subscribe" : "unsubscribe"), ["channelIds": [id]], who: who, change: true)
    }
    /// Whether the account likes the song, and the key to its words.
    func about(_ video: String, _ who: Person) async throws -> (like: Liking, words: String?) {
        let j = try await music("next", ["videoId": video, "isAudioOnly": true], who: who)
        let l: Liking =
            switch j.all("likeStatus").first?.string {
            case "LIKE": .like
            case "DISLIKE": .dislike
            default: .none
            }
        let tab = j.all("tabRenderer").first {
            $0["endpoint"]["browseEndpoint"]["browseId"].string?.hasPrefix("MPLY") == true
                && $0["unselectable"].v as? Bool != true
        }
        return (l, tab?["endpoint"]["browseEndpoint"]["browseId"].string)
    }
    /// The words as YouTube Music has them, nil where it has none. With times only its phone apps are given them; asked
    /// as one, without an account.
    /// `sure`: false where the times could not be asked for; then the words are not kept, and asked for again.
    func lyrics(_ key: String) async throws -> (Lyrics?, sure: Bool) {
        var r = URLRequest(url: URL(string: "\(Self.origin)/youtubei/v1/browse?prettyPrint=false")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(
            "com.google.android.apps.youtube.music/7.21.50 (Linux; U; Android 14) gzip",
            forHTTPHeaderField: "User-Agent")
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "browseId": key,
            "context": [
                "client": ["clientName": "ANDROID_MUSIC", "clientVersion": "7.21.50", "hl": "en", "gl": Self.land]
            ],
        ])
        let timed = try? J(data: await send(r))
        if let d = timed?.all("timedLyricsModel").first?["lyricsData"] {
            let l = d["timedLyricsData"].array.compactMap { x in
                x["lyricLine"].string.map {
                    Lyrics.Line(
                        text: $0 == "♪" ? "" : $0,
                        start: x["cueRange"]["startTimeMilliseconds"].string.flatMap(Double.init).map { $0 / 1000 })
                }
            }
            if !l.isEmpty { return (Lyrics(lines: l, source: d["sourceMessage"].string ?? ""), true) }
        }
        let j = try await music("browse", ["browseId": key])
        guard let s = j.all("musicDescriptionShelfRenderer").first, case let w = s["description"].text, !w.isEmpty
        else { return (nil, timed != nil) }
        let l = w.components(separatedBy: .newlines).map { Lyrics.Line(text: $0) }
        return (Lyrics(lines: l, source: s["footer"].text), timed != nil)
    }

    struct Found: Sendable {
        var artists: [ArtistPage] = [], discs: [Disc] = [], songs: [Track] = [], lists: [Disc] = []
    }
    /// `casts`: the account follows podcasts, so they stand before the playlists; for all others after the first three,
    /// where they are still seen without a scroll, or nobody would find a first one.
    func search(_ q: String, casts: Bool = false) async throws -> Found {
        // The numbers are the site's own filters «Artists», «Albums» and «Songs», then «Community playlists» and
        // «Featured playlists».
        func rows(_ kind: String) async throws -> [J] {
            try await music(
                "search",
                [
                    "query": q,
                    "params": kind == "JQ"
                        ? "EgWKAQJQAWoMEA4QChADEAQQCRAF"
                        : kind.count == 1
                            ? "EgWKAQI\(kind)AWoMEA4QChADEAQQCRAF" : "EgeKAQQoA\(kind)BagwQDhAKEAMQBRAJEAQ%3D",
                ]
            ).all("musicShelfRenderer").first?["contents"].array.map { $0["musicResponsiveListItemRenderer"] } ?? []
        }
        async let a = rows("g")
        async let d = rows("Y")
        async let s = rows("I")
        async let c = rows("EA")
        async let y = rows("Dg")
        async let p = rows("JQ")
        let shows = ((try? await p) ?? []).prefix(5).compactMap(show)
        let decks = ((try? await c) ?? []).compactMap(deck) + ((try? await y) ?? []).compactMap(deck)
        return Found(
            artists: try await a.compactMap(face), discs: try await d.compactMap(disc),
            songs: try await s.compactMap(track),
            lists: decks.prefix(casts ? 0 : 3) + shows + decks.dropFirst(casts ? 0 : 3))
    }
    /// A song by its number alone, as the site puts it into its queue.
    func song(_ video: String) async throws -> Track {
        guard let r = try await music("music/get_queue", ["videoIds": [video]]).all("playlistPanelVideoRenderer").first
        else { throw Fault.refused("YouTube Music does not have this song.") }
        // «artist, artist • album • year»
        let line = r["longBylineText"].runs
        let who = Array(line.prefix { $0["text"].string != " • " })
        let album = line.first {
            $0["navigationEndpoint"]["browseEndpoint"]["browseId"].string?.hasPrefix("MPRE") == true
        }
        let t = Track(
            video: video, title: r["title"].text, artists: names(who).filter { !$0.name.isEmpty },
            seconds: r["lengthText"].text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) },
            art: art(r["thumbnail"]),
            album: album?["text"].string, albumID: album?["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
            explicit: strong(r["badges"]))
        return Self.isEpisode(r) ? Self.aired(t, line) : t
    }
    /// The same in what the account has saved.
    func search(_ q: String, in who: Person) async throws -> Found {
        let r = try await music("search", ["query": q, "params": "agIYBA%3D%3D"], who: who).all("musicShelfRenderer")
            .flatMap { $0["contents"].array }.map { $0["musicResponsiveListItemRenderer"] }
        return Found(
            artists: r.compactMap(face), discs: r.compactMap(disc),
            songs: r.compactMap { $0["navigationEndpoint"]["browseEndpoint"].v == nil ? track($0) : nil })
    }

    func artist(_ a: Artist) async throws -> ArtistPage {
        guard let id = a.id else { throw Fault.odd() }
        async let told = about(id)
        let j = try await music("browse", ["browseId": id])
        let head = Self.head(j)
        let en = head["title"].text
        var page = ArtistPage(artist: Artist(name: a.name, id: id), art: art(head["thumbnail"]), songs: [])
        page.about = await told
        page.about.audience = head["monthlyListenerCount"].text.isEmpty ? nil : head["monthlyListenerCount"].text
        if page.about.text.isEmpty { page.about.tell(head["description"].text) }
        if page.about.text.isEmpty { page.about.text = page.about.late }
        // Songs of playlists have the name as the artist writes it, the page may have it turned into Latin letters
        // (Валентин Стрыкало, Valentin Strykalo).
        if !en.isEmpty, !page.about.names.contains(a.name) { page.artist.name = en }
        for s in j.all("musicCarouselShelfRenderer") {
            let h = s["header"]["musicCarouselShelfBasicHeaderRenderer"]["title"]["runs"][0]
            let all = s["contents"].array.compactMap { if case .disc(let d)? = tile($0), d.isAlbum { d } else { nil } }
            guard !all.isEmpty else { continue }
            let b = h["navigationEndpoint"]["browseEndpoint"]
            let d = ArtistPage.Discs(
                all: all, more: b["browseId"].string.flatMap { i in b["params"].string.map { (i, $0) } })
            switch h["text"].string {
            case "Albums": page.albums = d
            case "Singles & EPs", "Singles", "EPs": page.singles = d
            default: break
            }
        }
        guard let shelf = j.all("musicShelfRenderer").first else { return page }
        // The five songs of the page are there at once; the whole list, up to a hundred at a time, comes after them.
        page.songs = shelf["contents"].array.compactMap { track($0["musicResponsiveListItemRenderer"]) }
        if let more = shelf["title"]["runs"][0]["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
            more.hasPrefix("VL")
        {
            page.more = String(more.dropFirst(2))
        }
        return page
    }

    private static func head(_ j: J) -> J {
        let h = j["header"]
        return h["musicImmersiveHeaderRenderer"].v != nil
            ? h["musicImmersiveHeaderRenderer"] : h["musicVisualHeaderRenderer"]
    }
    /// The languages an artist is told of in, the first that has a text; nil: the Mac's own, in their order
    /// (`canticum-cli artist-language`).
    static var tongues: [String]? {
        get { settings.stringArray(forKey: "tongues") }
        set { settings.set(newValue, forKey: "tongues") }
    }
    /// The text in the languages chosen (the English one is on the page itself), and the avatar, which only the
    /// ordinary YouTube has.
    /// The page waits for it no longer than three seconds, and does without what did not come.
    private func about(_ id: String) async -> ArtistPage.About {
        func page(_ hl: String) async -> J? {
            try? await within(3) { try await Self.head(self.music("browse", ["browseId": id], hl: hl)) }
        }
        // Two languages besides English, which is on the page itself. Those that stand after it in the list are asked
        // too: a name is written there as the artist writes it, and their text is told where there is no English one.
        let all = (Self.tongues ?? Locale.preferredLanguages).compactMap {
            $0.split(separator: "-").first.map(String.init)
        }
        let before = Set(all.prefix { $0 != "en" })
        let tongues = all.filter { $0 != "en" }.reduce(into: [String]()) {
            if !$0.contains($1), $0.count < 2 { $0.append($1) }
        }
        async let one = tongues.isEmpty ? nil : page(tongues[0])
        async let two = tongues.count < 2 ? nil : page(tongues[1])
        async let face = try? within(3) { try await self.face(id) }
        var a = ArtistPage.About()
        a.face = await face ?? nil
        for (n, h) in [await one, await two].enumerated() {
            guard let h else { continue }
            a.names.append(h["title"].text.trimmingCharacters(in: .whitespaces))
            var t = ArtistPage.About()
            t.tell(h["description"].text)
            if before.contains(tongues[n]) {
                if a.text.isEmpty { a.text = t.text }
            } else if a.late.isEmpty {
                a.late = t.text
            }
        }
        return a
    }
    private func face(_ id: String) async throws -> String? {
        let j = try await web("browse", ["browseId": id])
        return art(j["metadata"]["channelMetadataRenderer"]["avatar"])
    }

    /// A new playlist, seen by its maker alone; returns its id.
    func create(_ title: String, _ who: Person) async throws -> String {
        guard
            let id = try await music(
                "playlist/create", ["title": title, "privacyStatus": "PRIVATE"], who: who, change: true)["playlistId"]
                .string
        else { throw Fault.odd() }
        return id
    }
    func delete(_ list: String, _ who: Person) async throws {
        _ = try await music("playlist/delete", ["playlistId": list], who: who, change: true)
    }
    func rename(_ list: String, _ title: String, _ who: Person) async throws {
        _ = try await edit(list, ["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": title], who)
    }
    func show(_ list: String, to privacy: String, _ who: Person) async throws {
        _ = try await edit(list, ["action": "ACTION_SET_PLAYLIST_PRIVACY", "playlistPrivacy": privacy], who)
    }
    /// The biggest there is of the picture a playlist has.
    func cover(of list: String, _ who: Person) async throws -> String? {
        art(
            try await music("browse", ["browseId": "VL" + Playlist.real(list)], who: who).all(
                "musicResponsiveHeaderRenderer"
            ).first?["thumbnail"] ?? J(nil))
    }
    /// A picture of one's own for a playlist, a square JPEG: it is handed over first, and the playlist is told its
    /// number.
    func cover(_ list: String, _ jpeg: Data, _ who: Person) async throws {
        func ask(_ u: URL, _ body: Data, _ how: [String: String]) async throws -> (Data, HTTPURLResponse) {
            var r = URLRequest(url: u)
            r.httpMethod = "POST"
            r.httpBody = body
            r.timeoutInterval = 60
            for (k, v) in try Self.signed(who, Self.origin).merging(
                ["User-Agent": Self.siteAgent, "Content-Type": "application/x-www-form-urlencoded;charset=utf-8"],
                uniquingKeysWith: { $1 }
            ).merging(how, uniquingKeysWith: { $1 }) { r.setValue(v, forHTTPHeaderField: k) }
            do {
                let (d, a) = try await net.data(for: r)
                guard let a = a as? HTTPURLResponse, a.statusCode == 200 else {
                    throw Fault.unwell((a as? HTTPURLResponse)?.statusCode ?? 0)
                }
                return (d, a)
            } catch is URLError { throw Fault.offline }
        }
        let (_, a) = try await ask(
            URL(string: Self.origin + "/playlist_image_upload/playlist_custom_thumbnail")!, Data(),
            [
                "X-Goog-Upload-Command": "start", "X-Goog-Upload-Protocol": "resumable",
                "X-Goog-Upload-Header-Content-Length": "\(jpeg.count)",
            ])
        guard let to = a.value(forHTTPHeaderField: "x-goog-upload-url").flatMap(URL.init(string:)),
            to.scheme == "https",
            to.host()?.hasSuffix(".youtube.com") == true || to.host()?.hasSuffix(".google.com") == true
                || to.host()?.hasSuffix(".googleapis.com") == true
        else { throw Fault.odd() }
        guard
            let blob = try await J(
                data: ask(to, jpeg, ["X-Goog-Upload-Command": "upload, finalize", "X-Goog-Upload-Offset": "0"]).0
            )["encryptedBlobId"].string
        else { throw Fault.odd() }
        _ = try await edit(
            list,
            [
                "action": "ACTION_SET_CUSTOM_THUMBNAIL",
                "addedCustomThumbnail": [
                    "imageKey": ["type": "PLAYLIST_IMAGE_TYPE_CUSTOM_THUMBNAIL", "name": "studio_square_thumbnail"],
                    "playlistScottyEncryptedBlobId": blob,
                ],
            ], who)
    }

    private func edit(_ list: String, _ action: [String: Any], _ who: Person) async throws -> J {
        let j = try await music(
            "browse/edit_playlist", ["playlistId": Playlist.real(list), "actions": [action]], who: who, change: true)
        guard j["status"].string == "STATUS_SUCCEEDED" else {
            throw Fault.refused("YouTube Music did not change the playlist.")
        }
        return j
    }
    /// Adds to the end; returns the new place's id.
    func add(_ video: String, to list: String, _ who: Person) async throws -> String {
        // Without SKIP YouTube looks for a double in a list that may be seconds old, and refuses a song just taken out;
        // doubles are looked for here.
        let j = try await edit(
            list, ["action": "ACTION_ADD_VIDEO", "addedVideoId": video, "dedupeOption": "DEDUPE_OPTION_SKIP"], who)
        guard let e = j.all("playlistEditVideoAddedResultData").first?["setVideoId"].string else { throw Fault.odd() }
        return e
    }
    func remove(_ t: Track, from list: String, _ who: Person) async throws {
        _ = try await edit(
            list, ["action": "ACTION_REMOVE_VIDEO", "setVideoId": t.entry!, "removedVideoId": t.video], who)
    }
    /// `next` nil: to the end.
    func move(_ entry: String, before next: String?, in list: String, _ who: Person) async throws {
        var a: [String: Any] = ["action": "ACTION_MOVE_VIDEO_BEFORE", "setVideoId": entry]
        if let next { a["movedSetVideoIdSuccessor"] = next }
        _ = try await edit(list, a, who)
    }
    /// «Save to library»: every song added to a playlist is there too.
    func save(_ token: String, _ who: Person) async throws {
        _ = try await music("feedback", ["feedbackTokens": [token]], who: who)
    }

    // MARK: reading rows

    private func column(_ r: J, _ i: Int) -> J {
        r["flexColumns"][i]["musicResponsiveListItemFlexColumnRenderer"]["text"]
    }
    private func art(_ j: J) -> String? { j.all("thumbnails").first?.array.last?["url"].string }
    /// The names in a line of words, those with a page and those without. What joins them («, », « & », « • ») takes
    /// turns with them.
    private func names(_ runs: [J]) -> [Artist] {
        runs.enumerated().filter { $0.offset % 2 == 0 }.map(\.element).map {
            Artist(name: $0["text"].string ?? "", id: $0["navigationEndpoint"]["browseEndpoint"]["browseId"].string)
        }
    }
    /// Rows of a search: an artist, an album. In one's own library the page of an artist is that of the saved songs,
    /// MPLA before the artist's own address.
    private func face(_ r: J) -> ArtistPage? {
        guard var id = r["navigationEndpoint"]["browseEndpoint"]["browseId"].string else { return nil }
        if id.hasPrefix("MPLA") { id = String(id.dropFirst(4)) }
        return id.hasPrefix("UC")
            ? ArtistPage(artist: Artist(name: column(r, 0).text, id: id), art: art(r["thumbnail"]), songs: []) : nil
    }
    private func star(_ r: J) -> Star? {
        face(r).map { Star(artist: $0.artist, art: $0.art, sub: column(r, 1).text.replacing(#/^Artist • /#, with: "")) }
    }
    /// A playlist among what was found: anybody's, his own too once it is public.
    private func deck(_ r: J) -> Disc? {
        guard let id = r["navigationEndpoint"]["browseEndpoint"]["browseId"].string, id.hasPrefix("VL") else {
            return nil
        }
        return Disc(
            id: id, title: column(r, 0).text, sub: column(r, 1).text.replacing(#/^Playlist • /#, with: ""),
            art: art(r["thumbnail"]), list: String(id.dropFirst(2)))
    }
    /// A podcast among what was found.
    private func show(_ r: J) -> Disc? {
        guard let id = r["navigationEndpoint"]["browseEndpoint"]["browseId"].string, id.hasPrefix("MPSP") else {
            return nil
        }
        return Disc(
            id: id, title: column(r, 0).text, sub: "Podcast • " + column(r, 1).text, art: art(r["thumbnail"]),
            list: String(id.dropFirst(4)))
    }
    private func disc(_ r: J) -> Disc? {
        guard let id = r["navigationEndpoint"]["browseEndpoint"]["browseId"].string, id.hasPrefix("MPRE") else {
            return nil
        }
        return Disc(
            id: id, title: column(r, 0).text, sub: column(r, 1).text, art: art(r["thumbnail"]),
            list: r.all("playlistId").compactMap(\.string).first { $0.hasPrefix("OLAK") })
    }
    /// A cover with two lines under it, or a row of a song: what stands in Home, on an artist's page, among saved
    /// albums. nil: of a kind not shown here (podcasts).
    private func tile(_ x: J) -> Tile? {
        if case let r = x["musicResponsiveListItemRenderer"], r.v != nil {
            return track(r).map {
                var t = $0
                t.entry = nil
                return .song(t)
            }
        }
        let r = x["musicTwoRowItemRenderer"]
        let title = r["title"].text
        let sub = r["subtitle"]
        let pic = art(r["thumbnailRenderer"])
        guard let id = r["navigationEndpoint"]["browseEndpoint"]["browseId"].string else {
            guard let v = r["navigationEndpoint"]["watchEndpoint"]["videoId"].string else { return nil }
            let who = names(sub.runs).filter { $0.id != nil }
            return .song(
                Track(
                    video: v, title: title, artists: who.isEmpty ? [Artist(name: sub.text)] : who, seconds: 0, art: pic,
                    explicit: strong(r["subtitleBadges"])))
        }
        if id.hasPrefix("UC") { return .star(Star(artist: Artist(name: title, id: id), art: pic, sub: sub.text)) }
        guard id.hasPrefix("MPRE") || id.hasPrefix("VL") else { return nil }
        return .disc(
            Disc(
                id: id, title: title, sub: sub.text, art: pic,
                list: id.hasPrefix("VL")
                    ? String(id.dropFirst(2)) : r.all("playlistId").compactMap(\.string).first { $0.hasPrefix("OLAK") })
        )
    }
    private func track(_ r: J) -> Track? {
        guard let video = r["playlistItemData"]["videoId"].string ?? r.all("watchEndpoint").first?["videoId"].string
        else { return nil }
        // Songs in a list have the length in a column of its own; in search it is the last word of the line «artist •
        // album • 4:36».
        var line = column(r, 1).runs
        if line.count > 2, ["Song", "Video"].contains(line[0]["text"].string), line[1]["text"].string == " • " {
            line.removeFirst(2)
        }  // some rows say first what they are
        let who = line.prefix { $0["text"].string != " • " }
        let artists = names(Array(who)).filter { !$0.name.isEmpty }
        let long = r["fixedColumns"][0]["musicResponsiveListItemFixedColumnRenderer"]["text"].text
        let time = long.isEmpty ? line.last?["text"].string ?? "" : long
        let secs = time.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        let save = r["menu"]["menuRenderer"]["items"].array.map { $0["toggleMenuServiceItemRenderer"] }
            .first {
                $0["defaultIcon"]["iconType"].string == "BOOKMARK_BORDER" && ($0["isToggled"].v as? Bool) != true
            }?["defaultServiceEndpoint"]["feedbackEndpoint"]["feedbackToken"].string
        let words = (1..<4).flatMap { column(r, $0).runs }
        let album = words.first {
            $0["navigationEndpoint"]["browseEndpoint"]["browseId"].string?.hasPrefix("MPREb") == true
        }
        var t = Track(
            video: video, entry: r["playlistItemData"]["playlistSetVideoId"].string, title: column(r, 0).text,
            artists: artists, seconds: secs, art: art(r["thumbnail"]), saveToken: save,
            album: album?["text"].string, albumID: album?["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
            plays: words.compactMap { $0["text"].string }.first { $0.hasSuffix(" plays") }.flatMap(count),
            explicit: strong(r["badges"]))
        if Self.isEpisode(r) { t = Self.aired(t, words) }
        return t
    }
    private static func isEpisode(_ r: J) -> Bool {
        r.all("musicVideoType").contains { $0.string == "MUSIC_VIDEO_TYPE_PODCAST_EPISODE" }
    }
    /// A row that is an episode, in whatever list: its podcast and its day stand among the words where a song has its
    /// artists and its album.
    private static func aired(_ t: Track, _ words: [J]) -> Track {
        var t = t
        let show = words.first {
            $0["navigationEndpoint"]["browseEndpoint"]["browseId"].string?.hasPrefix("MPSP") == true
        }
        t.album = show?["text"].string
        t.albumID = show?["navigationEndpoint"]["browseEndpoint"]["browseId"].string
        t.artists = show.map { [Artist(name: $0["text"].string ?? "")] } ?? []
        t.released = words.lazy.compactMap { $0["text"].string.flatMap(day) }.first
        t.episode = Episode()
        return t
    }
    private func strong(_ badges: J) -> Bool? {
        badges.all("iconType").contains { $0.string == "MUSIC_EXPLICIT_BADGE" } ? true : nil
    }
}

extension ArtistPage.About {
    /// Under a text from Wikipedia stand its address and licence, both cut short by YouTube («Linkin_....»), so of no
    /// use even as links: left out.
    mutating func tell(_ s: String) { text = Self.plain(s) }
    static func plain(_ s: String) -> String {
        s.replacing(#/\s*\S{1,20} Wikipedia \(http[^\n]*$/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
