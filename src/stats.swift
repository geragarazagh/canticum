import Foundation

/// `canticum-cli stats`: the journal read into figures. Works with the app closed. Everything here is a reading of the
/// journal's lines, so a definition may change and the old months are counted anew by it. Counted as the big services
/// do where they agree:
/// a play is 30 seconds of sound (Spotify, Apple; a song shorter than a minute: half of it).
struct Stats {
    static let help = """
        usage: canticum-cli stats [PERIOD] [--top N] [--json]      also with the app closed
          PERIOD   today, yesterday, week, month, year (the last 7, 30, 365 days), all (default), 2026, 2026-12, 2026-12-26, or FROM..TO of such days
               canticum-cli journal [PERIOD]                       the lines themselves, a JSON each
          play     30 s of sound, or half of a song shorter than a minute
          skip     Next or another song chosen more than 10 s before the end; an early one: in the first 30 s
          whole    heard to within 10 s of its end
        """
    struct One {
        var h: Heard
        var day: String, hour: Int, week: Int
        var start: Date, end: Date
        var counts: Bool { h.heard >= min(30, h.length / 2) }
        var skip: Bool { ["next", "another"].contains(h.ended) && h.to < h.length - 10 }
        var early: Bool { skip && h.heard < 30 }
        var whole: Bool { h.ended == "end" || h.to >= h.length - 10 }
        var name: String { h.title + " — " + h.artists.joined(separator: ", ") }
        var first: String { h.artists.first ?? "?" }
    }

    // MARK: reading

    static func lines() -> [Data] {
        let l =
            ((try? FileManager.default.contentsOfDirectory(at: Journal.folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }.sorted { $0.path < $1.path }
        var out = l.flatMap { (try? Data(contentsOf: $0))?.split(separator: 10).map { Data($0) } ?? [] }
        // the song that is on
        if let d = try? Data(contentsOf: Journal.folder.appending(path: "now.json")), d.count > 4 { out.append(d) }
        return out
    }
    static func date(_ s: String) -> Date? { try? Date(s, strategy: .iso8601) }
    /// A song broken off by a quit, a crash or a long pause and taken up at that place is one hearing.
    static func hearings(_ l: [Data]) -> [One] {
        var out: [One] = []
        let cal = Calendar(identifier: .gregorian)
        for d in l {
            guard let h = try? JSONDecoder().decode(Heard.self, from: d), h.kind == "play", let a = date(h.at),
                let b = date(h.until)
            else { continue }
            if h.began == "resumed", var p = out.last, p.h.video == h.video,
                ["quit", "crash", "left", "stop"].contains(p.h.ended ?? ""), abs(p.h.to - h.from) < 5
            {
                p.h.heard += h.heard
                p.h.to = h.to
                p.h.ended = h.ended
                p.h.endedBy = h.endedBy
                p.h.until = h.until
                p.h.acts += h.acts
                p.end = b
                out[out.count - 1] = p
                continue
            }
            // The day and the hour as the clock on the wall showed them then: read from the line, not turned into the
            // zone of today.
            let day = String(h.at.prefix(10))
            let noon = date(day + "T12:00:00Z")!
            var utc = cal
            utc.timeZone = .gmt
            out.append(
                One(
                    h: h, day: day, hour: Int(h.at.dropFirst(11).prefix(2)) ?? 0,
                    week: (utc.component(.weekday, from: noon) + 5) % 7, start: a, end: b))
        }
        return out
    }
    /// First and last day, as «2026-12-01».
    static func period(_ s: String) -> (String, String)? {
        func day(_ back: Int) -> String {
            String(Journal.stamp(Calendar.current.date(byAdding: .day, value: -back, to: .now)!).prefix(10))
        }
        switch s {
        case "today": return (day(0), day(0))
        case "yesterday": return (day(1), day(1))
        case "week": return (day(6), day(0))
        case "month": return (day(29), day(0))
        case "year": return (day(364), day(0))
        case "all": return ("0000", "9999")
        default:
            let p = s.components(separatedBy: "..")
            guard p.count <= 2, p.allSatisfy({ $0.wholeMatch(of: /\d{4}(-\d\d){0,2}/) != nil }) else { return nil }
            return (p[0], p.last! + "~")  // «2026-12~» stands after every day of December
        }
    }

    // MARK: counting

    static func run(_ words: [String]) -> Never {
        func fail(_ s: String) -> Never {
            FileHandle.standardError.write(Data((s + "\n").utf8))
            exit(2)
        }
        var w = Array(words.dropFirst())
        var top = 15
        var json = false
        if w.contains("--help") || w.contains("-h") {
            print(help)
            exit(0)
        }
        if let i = w.firstIndex(of: "--top") {
            guard w.count > i + 1, let n = Int(w[i + 1]), n > 0 else { fail("--top N") }
            top = n
            w.removeSubrange(i...(i + 1))
        }
        if let i = w.firstIndex(of: "--json") {
            json = true
            w.remove(at: i)
        }
        guard w.count <= 1, let (from, to) = period(w.first ?? "all") else { fail(help) }
        let raw = lines()
        if raw.isEmpty, !Journal.on { fail("nothing is written down of what is listened to: canticum-cli log on") }
        let inside = { (d: String) in d >= from && d <= to }
        if words[0] == "journal" {
            for d in raw {
                if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let at = o["at"] as? String,
                    inside(String(at.prefix(10)))
                {
                    print(String(decoding: d, as: UTF8.self))
                }
            }
            exit(0)
        }
        // Episodes are no music: told apart, by their time.
        let whole = hearings(raw)
        let all = whole.filter { $0.h.episode != true }
        let casts = whole.filter { $0.h.episode == true && inside($0.day) }
        if !Journal.on {
            FileHandle.standardError.write(Data("nothing is written down now: canticum-cli log on\n".utf8))
        }
        let other = raw.compactMap { try? JSONDecoder().decode([String: String].self, from: $0) }.filter {
            inside(String(($0["at"] ?? "").prefix(10)))
        }
        var r = Stats(all: all, now: all.filter { inside($0.day) }, notes: other, from: from, top: top).report()
        if !casts.isEmpty {
            let time = Stats.time(casts.reduce(0) { $0 + $1.h.heard })
            r.append(("Podcasts", ["\(Set(casts.map(\.h.video)).count) of their episodes, \(time)"]))
        }
        if json {
            if let d = try? JSONSerialization.data(
                withJSONObject: Dictionary(uniqueKeysWithValues: r.map { ($0.0, $0.1) }),
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            {
                print(String(decoding: d, as: UTF8.self))
            }
        } else {
            print(r.map { "## " + $0.0 + "\n" + $0.1.joined(separator: "\n") }.joined(separator: "\n\n"))
        }
        exit(0)
    }
    var all: [One], now: [One], notes: [[String: String]], from: String, top: Int

    static func time(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return s < 60 ? "\(Int(s.rounded())) s" : m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }
    static func share(_ a: Int, _ b: Int) -> String {
        b == 0 ? "-" : "\(Int((Double(a) * 100 / Double(b)).rounded())) %"
    }

    func report() -> [(String, [String])] {
        guard !now.isEmpty else {
            return [("Nothing was played", ["The journal begins " + (all.first?.day ?? "with the next song") + "."])]
        }
        typealias S = Stats
        let plays = now.filter(\.counts)
        let total = now.reduce(0) { $0 + $1.h.heard }
        let days = Dictionary(grouping: now, by: \.day)
        let genres = Genres.load()
        let earlier = Set(all.filter { $0.counts && $0.day < now[0].day }.map(\.h.video))
        let earlierArtists = Set(all.filter { $0.counts && $0.day < now[0].day }.flatMap(\.h.artists))
        func sum(_ l: [One]) -> Double { l.reduce(0) { $0 + $1.h.heard } }
        func ranked(_ key: (One) -> [String], songs: Bool = false) -> [String] {
            var d: [String: [One]] = [:]
            for p in now { for k in key(p) { d[k, default: []].append(p) } }
            return d.map { ($0, $1.count(where: \.counts), sum($1), Set($1.map(\.h.video)).count) }.filter { $0.1 > 0 }
                .sorted { ($0.1, $0.2, $1.0) > ($1.1, $1.2, $0.0) }.prefix(top)
                .map {
                    "\($0.0): \($0.1) play\($0.1 == 1 ? "" : "s"), \(S.time($0.2))"
                        + (songs ? ", \($0.3) song\($0.3 == 1 ? "" : "s")" : "")
                }
        }
        // Half an hour without music parts one sitting from the next.
        var sits: [[One]] = []
        for p in now {
            if let l = sits.last?.last, p.start.timeIntervalSince(l.end) < 1800 {
                sits[sits.count - 1].append(p)
            } else {
                sits.append([p])
            }
        }
        let long = sits.max { sum($0) < sum($1) }!
        let best = days.max { sum($0.value) < sum($1.value) }!
        var run = 0
        var longest = 0
        var last: Date?
        for d in days.keys.sorted() {
            let t = S.date(d + "T12:00:00Z")!
            run = last.map { t.timeIntervalSince($0) < 90000 } == true ? run + 1 : 1
            longest = max(longest, run)
            last = t
        }
        let by = Dictionary(grouping: now, by: \.h.video)
        let skips = now.filter(\.skip)
        let asked = now.filter { $0.h.length > 0 }
        var out: [(String, [String])] = []
        out.append(
            (
                "Whole",
                [
                    "from \(now[0].h.at) to \(now.last!.h.until), journal since \(all[0].day)",
                    "sound \(S.time(total)); \(plays.count) plays of \(Set(plays.map(\.h.video)).count) songs by \(Set(plays.flatMap(\.h.artists)).count) artists; \(now.count) songs begun",
                    "days with music \(days.count), \(S.time(total / Double(days.count))) a day of them; days in a row \(longest); most on \(best.key): \(S.time(sum(best.value)))",
                    "sittings \(sits.count), \(S.time(total / Double(sits.count))) each; the longest \(long[0].h.at.prefix(16)): \(S.time(sum(long))), \(long.count) songs",
                    "first song \(now[0].name); last \(now.last!.name)",
                    "new to the journal: \(Set(plays.map(\.h.video)).subtracting(earlier).count) songs, \(Set(plays.flatMap(\.h.artists)).subtracting(earlierArtists).count) artists",
                ]
            ))
        out.append(("Songs", ranked { [$0.name] }))
        out.append(("Artists", ranked({ $0.h.artists }, songs: true)))
        out.append(("Albums", ranked({ p in p.h.album.map { [$0 + " — " + p.first] } ?? [] }, songs: true)))
        if !genres.songs.isEmpty || !genres.artists.isEmpty {  // `genres on`
            out.append(
                (
                    "Genres of the songs (Apple)",
                    ranked({ p in genres.songs[p.h.video]?.genre.map { [$0] } ?? ["not known yet"] }, songs: true)
                ))
            out.append(
                (
                    "Genres of the artists (MusicBrainz, the three first of each)",
                    ranked({ p in Array(genres.artists[p.first]?.genres.prefix(3) ?? []) }, songs: true)
                ))
        }
        out.append(
            (
                "Countries of the artists",
                ranked({ p in genres.artists[p.first]?.country.map { [$0] } ?? [] }, songs: true)
            ))
        out.append(
            ("Decades of release", ranked({ p in p.h.released.map { [$0.prefix(3) + "0s"] } ?? [] }, songs: true)))
        out.append(("Where from", ranked { p in p.h.list.map { ["\($0.kind) \($0.title ?? "?")"] } ?? ["?"] }))
        // How a song fares, whoever chose it. Two chances at least, or one hasty press would head the list.
        let twice = by.values.filter { $0.count > 1 }
        out.append(
            (
                "Skips",
                [
                    "\(skips.count) of \(asked.count) begun (\(S.share(skips.count, asked.count))), early \(now.count(where: \.early)); whole \(now.count(where: \.whole)) (\(S.share(now.count(where: \.whole), asked.count)))",
                    "a skip comes after \(S.time(skips.isEmpty ? 0 : skips.map(\.h.heard).sorted()[skips.count / 2])) (the middle one)",
                ]
                    + by.values.filter { $0.contains(where: \.skip) }.sorted {
                        let a = $0.count(where: \.skip)
                        let b = $1.count(where: \.skip)
                        return (a, Double(a) / Double($0.count), $1[0].name) > (
                            b, Double(b) / Double($1.count), $0[0].name
                        )
                    }.prefix(top).map { "\($0[0].name): skipped \($0.count(where: \.skip)) of \($0.count)" }
            ))
        out.append(
            (
                "Always heard whole (begun twice or more)",
                twice.filter { $0.allSatisfy(\.whole) }.sorted { ($0.count, $1[0].name) > ($1.count, $0[0].name) }
                    .prefix(top).map { "\($0[0].name): \($0.count) of \($0.count)" }
            ))
        out.append(
            (
                "Chosen by hand, not by the shuffle",
                {
                    let c = Dictionary(grouping: now.filter { ["chosen", "queued"].contains($0.h.began) }, by: \.name)
                    return c.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(top).map {
                        "\($0.key): \($0.value.count)"
                    }
                }()
            ))
        out.append(
            (
                "Begun again in the middle or sought back",
                {
                    let c = now.map { p in
                        (
                            p.name,
                            p.h.acts.count {
                                $0.what == "again" || ($0.what == "seek" && $0.to ?? .infinity < $0.pos - 1)
                            }
                        )
                    }.filter { $0.1 > 0 }
                    return Dictionary(c, uniquingKeysWith: +).sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(
                        top
                    ).map { "\($0.key): \($0.value)" }
                }()
            ))
        out.append(
            (
                "Most in one day",
                {
                    let c = Dictionary(grouping: plays) { $0.day + " " + $0.name }.filter { $0.value.count > 1 }
                    return c.sorted { ($0.value.count, $0.key) > ($1.value.count, $1.key) }.prefix(top).map {
                        "\($0.key): \($0.value.count)"
                    }
                }()
            ))
        // Songs played often before: ten at least before, none in this period.
        let gone = Dictionary(grouping: all.filter { $0.counts && $0.day < from }, by: \.h.video).filter {
            $0.value.count >= 5 && by[$0.key] == nil
        }
        if from > "0000" {
            out.append(
                (
                    "Left behind (5 plays or more before, none now)",
                    gone.values.sorted { $0.count > $1.count }.prefix(top).map {
                        "\($0[0].name): \($0.count), last \($0.last!.day)"
                    }
                ))
        }
        out.append(
            (
                "Hours of the day",
                (0..<24).compactMap { h in
                    let l = now.filter { $0.hour == h }
                    return l.isEmpty ? nil : String(format: "%02d", h) + ": " + S.time(sum(l))
                }
            ))
        out.append(
            (
                "Days of the week",
                ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].enumerated().compactMap { i, n in
                    let l = now.filter { $0.week == i }
                    return l.isEmpty ? nil : n + ": " + S.time(sum(l))
                }
            ))
        let months = days.count > 45
        let line = Dictionary(grouping: now) { months ? String($0.day.prefix(7)) : $0.day }
        out.append(
            (
                months ? "Months" : "Days",
                line.keys.sorted().map { k in
                    let l = line[k]!
                    return
                        "\(k): \(S.time(sum(l))), \(l.count(where: \.counts)) plays, skipped \(l.count(where: \.skip))"
                        + (months
                            ? "; "
                                + (Dictionary(grouping: l.filter(\.counts), by: \.first).max {
                                    $0.value.count < $1.value.count
                                }?.key ?? "-") : "")
                }
            ))
        func count(_ l: [String?]) -> String {
            Dictionary(grouping: l.compactMap { $0 }, by: { $0 }).sorted {
                ($0.value.count, $1.key) > ($1.value.count, $0.key)
            }.map { "\($0.key) \($0.value.count)" }.joined(separator: ", ")
        }
        let acts = now.flatMap(\.h.acts)
        let loud = now.compactMap { p in p.h.volume.map { ($0, p.h.heard) } }
        let w = loud.reduce(0) { $0 + $1.1 }
        out.append(
            (
                "How it is listened to",
                [
                    "a song began: " + count(now.map(\.h.began)), "it ended: " + count(now.map(\.h.ended)),
                    "a hand on: " + count(now.map(\.h.by) + now.map(\.h.endedBy) + acts.map(\.by)),
                    "shuffle \(S.share(now.count(where: \.h.shuffle), now.count)); pauses \(acts.count { $0.what == "pause" }), leaps \(acts.count { $0.what == "seek" }), songs begun again \(acts.count { $0.what == "again" })",
                    "window: " + count(now.map(\.h.view)), "output: " + count(now.map(\.h.output)),
                    "volume \(w > 0 ? "\(Int((loud.reduce(0) { $0 + $1.0 * $1.1 } / w * 100).rounded())) %" : "-") on the average",
                ]
            ))
        func told(_ k: String, _ f: ([String: String]) -> String) -> [String] {
            notes.filter { $0["kind"] == k }.map { ($0["at"] ?? "").prefix(10) + " " + f($0) }
        }
        out.append(
            (
                "Playlists changed",
                told("add") { "+ \($0["title"] ?? "") — \($0["artist"] ?? "") → \($0["playlist"] ?? "")" }
                    + told("remove") { "− \($0["title"] ?? "") — \($0["artist"] ?? "") ← \($0["playlist"] ?? "")" }
                    + told("new playlist") { "new: \($0["playlist"] ?? "")" }
                    + told("delete playlist") { "deleted: \($0["playlist"] ?? "")" }
            ))
        out.append(
            ("Looked for", told("search") { $0["words"] ?? "" } + told("artist") { "page of \($0["artist"] ?? "")" }))
        return out.filter { !$0.1.isEmpty }
    }
}
