import Foundation

/// YouTube Music tells no genre, so it comes from outside, for the statistics: of a song from Apple's open catalogue
/// (iTunes Search, no key),
/// of an artist, finer and with the country, from MusicBrainz (genres voted by people). Asked once for each, slowly,
/// behind everything else.
@MainActor final class Genres {
    /// Names of songs and artists go out to Apple and MusicBrainz for it, so it is done only for who asks:
    /// `canticum-cli genres on`.
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "genres") }
        set { UserDefaults.standard.set(newValue, forKey: "genres") }
    }
    static let shared = Genres()
    struct Song: Codable, Sendable {
        var genre: String?
        var at: Date
    }
    struct Maker: Codable, Sendable {
        var genres: [String]
        var country: String?
        var at: Date
    }
    struct Kept: Codable, Sendable {
        var songs: [String: Song] = [:]
        var artists: [String: Maker] = [:]
    }  // by video; by the artist's name
    nonisolated static let file = Library.folder.appending(path: "genres.json")
    nonisolated static func load() -> Kept {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
    }
    private var kept = load(), songs: [Track] = [], artists: [String] = [], running: Task<Void, Never>?

    func want(_ l: [Track]) {
        guard Self.on else { return }
        let old = Date.now - 90 * 86400  // not found: asked again in three months
        var s = Set(songs.map(\.video))
        var a = Set(artists)
        songs += l.filter { t in
            (kept.songs[t.video].map { $0.genre == nil && $0.at < old } ?? true) && s.insert(t.video).inserted
        }
        artists += l.compactMap { $0.artists.first?.name }.filter { n in
            !n.isEmpty && (kept.artists[n].map { $0.genres.isEmpty && $0.at < old } ?? true) && a.insert(n).inserted
        }
        guard running == nil, !(songs.isEmpty && artists.isEmpty), Library.test == nil else { return }
        running = Task {
            try? await Task.sleep(for: .seconds(20))
            async let one: () = apple()
            async let two: () = brainz()
            _ = await (one, two)
            running = nil
        }
    }
    private func keep() { if let d = try? JSONEncoder().encode(kept) { try? d.write(to: Self.file, options: .atomic) } }

    // Both ask for a pause between questions: Apple about 20 a minute, MusicBrainz one a second, and half the time it
    // is «currently busy» for everybody (measured 2026-12-26). A refusal or a cut line ends the round; the next launch
    // goes on.
    private func apple() async {
        while let t = songs.last {
            guard let g = await Self.apple(t) else {
                songs = []
                return
            }
            songs.removeAll { $0.video == t.video }
            kept.songs[t.video] = Song(genre: g.isEmpty ? nil : g, at: .now)
            keep()
            try? await Task.sleep(for: .seconds(3.2))
        }
    }
    private func brainz() async {
        while let n = artists.last {
            guard let m = await Self.brainz(n) else {
                artists = []
                return
            }
            artists.removeAll { $0 == n }
            kept.artists[n] = m
            keep()
        }
    }
    nonisolated private static func get(_ u: String, _ q: [String: String]) async -> [String: Any]? {
        var r = URLRequest(
            url: URL(string: u)!.appending(queryItems: q.map { .init(name: $0, value: $1) }), timeoutInterval: 15)
        r.setValue("music-genres/1.0", forHTTPHeaderField: "User-Agent")
        for wait in [0, 2, 2, 3, 5, 8, 15, 60] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if let (d, h) = try? await bareNet.data(for: r), (h as? HTTPURLResponse)?.statusCode == 200 {
                return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
            }
        }
        return nil
    }
    /// Letters and digits alone, in Latin: «Валентин Стрыкало» of YouTube is «Valentin Strykalo» of Apple.
    nonisolated static func plain(_ s: String) -> String {
        let s = s.replacing(/[(\[].*/, with: "")
        let l = (s.applyingTransform(.toLatin, reverse: false) ?? s).folding(
            options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return String(l.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
    /// "" when the catalogue does not have it, nil when it did not answer.
    nonisolated static func apple(_ t: Track) async -> String? {
        let name = t.artists.first?.name ?? ""
        let title = plain(t.title)
        let artist = plain(name)
        for shop in ["us", "ua"] {
            guard
                let r = await get(
                    "https://itunes.apple.com/search",
                    [
                        "term": name + " " + t.title.replacing(/[(\[].*/, with: ""), "entity": "song", "limit": "8",
                        "country": shop,
                    ])
            else { return nil }
            let l = (r["results"] as? [[String: Any]] ?? []).compactMap { x -> (Int, String)? in
                guard let g = x["primaryGenreName"] as? String else { return nil }
                let a = plain(x["artistName"] as? String ?? "")
                let n = plain(x["trackName"] as? String ?? "")
                let long = abs(Double(x["trackTimeMillis"] as? Int ?? 0) / 1000 - Double(t.seconds)) < 4
                let sameName = !title.isEmpty && !n.isEmpty && (n.hasPrefix(title) || title.hasPrefix(n))
                let sameArtist = !artist.isEmpty && !a.isEmpty && (a.contains(artist) || artist.contains(a))
                return sameName && sameArtist ? (3, g) : sameName && long ? (2, g) : sameArtist ? (1, g) : nil
            }
            if let best = l.enumerated().max(by: { ($0.element.0, -$0.offset) < ($1.element.0, -$1.offset) }) {
                return best.element.1
            }
            try? await Task.sleep(for: .seconds(3.2))
        }
        return ""
    }
    nonisolated static func brainz(_ n: String) async -> Maker? {
        try? await Task.sleep(for: .seconds(1.1))
        guard
            let r = await get(
                "https://musicbrainz.org/ws/2/artist",
                ["query": "artist:\"\(n.replacing("\"", with: ""))\"", "fmt": "json", "limit": "3"])
        else { return nil }
        guard
            let a = (r["artists"] as? [[String: Any]] ?? []).first(where: { x in
                (x["score"] as? Int ?? 0) >= 90
                    && ([x["name"] as? String ?? ""]
                        + (x["aliases"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }).contains {
                            plain($0) == plain(n)
                        }
            }), let id = a["id"] as? String
        else { return Maker(genres: [], country: nil, at: .now) }
        try? await Task.sleep(for: .seconds(1.1))
        guard let b = await get("https://musicbrainz.org/ws/2/artist/\(id)", ["inc": "genres", "fmt": "json"]) else {
            return nil
        }
        let g = (b["genres"] as? [[String: Any]] ?? []).sorted { $0["count"] as? Int ?? 0 > $1["count"] as? Int ?? 0 }
            .prefix(5).compactMap { $0["name"] as? String }
        return Maker(genres: Array(g), country: (b["country"] as? String) ?? (a["country"] as? String), at: .now)
    }
}
