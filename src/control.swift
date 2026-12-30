import AppKit

/// The app from a terminal, for people, agents and checks: one line in, one line out, through a port only this Mac
/// reaches.
@MainActor enum Control {
    nonisolated static let help = """
        usage: canticum-cli COMMAND      (the app must be open, but for stats and journal)
          stats [PERIOD]            what was listened to, how much, what is skipped: stats --help; journal [PERIOD]: the lines it is counted from
          status                    what plays, as JSON (left: songs of its list that have not sounded in this round of the shuffle)
          playlists                 the playlists of every account: id, number of songs, title, whose
          accounts | account NAME   who is signed in; whose name things are done in
          sort-albums title|artist|newest|oldest
          downloads                 the songs on the disk
          play-song NUMBER | download-song NUMBER | remove-download NUMBER      one of the songs shown, as a double click on it
          open LINK                 a link of YouTube Music: a song, an album, a playlist, an artist, a search
          home | albums | artists | podcasts | uploads   the pages of that account; discs: what stands on such a page, or among what was found
          album NUMBER              one of discs
          like | dislike            the song that plays; a second time takes it back
          repeat off|all|one        queue: what comes next | queue add NUMBER | queue move FROM TO | queue drop NUMBER
          lyrics                    the words of the song that plays, with their seconds; side queue|lyrics|off
          library WORDS | sift WORDS    looked for in the library; in the list on the screen (without words: all of it)
          arrange NUMBER BEFORE     a song of the shown playlist to another place
          cover PLAYLIST = FILE | privacy PLAYLIST = private|unlisted|public
          save | subscribe          the album or the artist on the screen into the library; a second time takes it out
          play PLAYLIST [NUMBER]    a playlist by its title or id, from its first song or the numbered one
          toggle | next | previous | stop
          shuffle on|off            sort title|artist|playlist|released|plays|time|none [down]
          speed N                   of episodes of podcasts: 0.5 to 2
          seek SECONDS | volume 0-100 | mute        the player's own loudness, beside the Mac's
          sleep off|song|SECONDS    the sleep timer: when this song ends, or after so long; mini [away]: the small player and back; away: no window at all
          show PLAYLIST | search WORDS | artist NAME | full PLAYLIST | full song | full off
          songs                     the list on the screen: number, id, title, artist, released, plays, time
          suggestions               what is offered under the shown playlist: songs by number, then playlists like it;
                                    suggestions play NUMBER | suggestions add NUMBER | suggestions other
          add NUMBER PLAYLIST | remove NUMBER | undo | redo
          new TITLE | rename PLAYLIST = TITLE | delete PLAYLIST       one's playlists at YouTube; a deleted one does not come back
          tabs | tab NUMBER | shut NUMBER | aside PLAYLIST | back | forward
          new-tab | reopen | double NUMBER | move NUMBER PLACE      a new tab, the last closed one back, a copy, another place in the strip
          download PLAYLIST | download all | files
          log [on|off]              every song heard and what was done is written down on this Mac, for stats; off at first
          save-songs [on|off]       a song liked or put into a playlist is saved to the disk by itself; off at first
          artist-language [LANGUAGES|default]      what artists are told of in, the first that has a text (ru uk), else English; default: the languages of the Mac
          save-added [on|off]       a song added to a playlist goes into the library too; off at first
          genres [on|off]           for the statistics the names of songs and artists are looked up at Apple and MusicBrainz; off at first
          refresh
          update                    looks for a newer version and installs it
          --version | --help
        """
    private static var lib: Library { .shared }
    /// false: the app is open already, as another copy.
    static func listen() -> Bool { Port.open { w in Journal.by("terminal") { answer(w) } } }
    nonisolated static func ask(_ w: [String]) -> Never {
        if ["-h", "--help", "help"].contains(w[0]) {
            print(help)
            exit(0)
        }
        if ["stats", "journal"].contains(w[0]) { Stats.run(w) }
        if w[0] == "--version" {
            print(Port.version)
            exit(0)
        }
        if w[0] == "update" { Updates.run { Port.send([$0]) } }
        var w = w
        // The app stands in another folder than the terminal.
        if w[0] == "cover", let i = w.firstIndex(of: "="), i + 1 < w.count {
            let p = w[(i + 1)...].joined(separator: " ")
            w = Array(w[...i]) + [URL(filePath: p).standardizedFileURL.path]
        }
        Port.run(w)
    }
    private static func answer(_ w: [String]) -> String {
        let p = lib.player
        let rest = w.dropFirst().joined(separator: " ")
        var discs: [Disc] {
            func only(_ l: [Tile]) -> [Disc] { l.compactMap { if case .disc(let d) = $0 { d } else { nil } } }
            return switch lib.screen {
            case .home(let a): only(lib.front(a).rows.flatMap(\.tiles))
            case .albums(let a): lib.albums(a)
            case .podcasts(let a): lib.has[a]?.casts ?? []
            case .artist(let a): (lib.sheet(a).page?.albums.all ?? []) + (lib.sheet(a).page?.singles.all ?? [])
            default: lib.find(lib.screen).discs
            }
        }
        func list(_ n: String) -> Playlist? {
            let all = lib.playlists.filter { $0.who == lib.active } + lib.playlists.filter { $0.who != lib.active }
            let same = all.filter { $0.title.localizedCaseInsensitiveCompare(n) == .orderedSame }
            // Of two called alike the acting account's; two of its own are not guessed between (`none`).
            let own = same.filter { $0.who == lib.active }
            let l =
                all.first { $0.id == n }
                ?? (own.count > 1 || own.isEmpty && same.count > 1 ? nil : own.first ?? same.first)
            // One just made has no number at YouTube for a moment.
            return l.flatMap { lib.isNew($0) ? nil : $0 }
        }
        func none(_ n: String) -> String {
            let same = lib.playlists.filter { $0.title.localizedCaseInsensitiveCompare(n) == .orderedSame }
            if same.count > 1 {
                return "!several are called so, give the id: "
                    + same.map { "\($0.id) (\($0.tracks.count) songs, \($0.who?.name ?? ""))" }.joined(separator: ", ")
            }
            return lib.playlists.contains { lib.isNew($0) && $0.title == n }
                ? "!\(n) is being made at YouTube Music: in a moment" : "!no such playlist: \(n)"
        }
        switch Port.common(w, lib) {
        case .say(let s): return s
        case .done: return status
        case .unknown: break
        }
        switch w.first {
        case "status": break
        case "update":
            Updates.shared.ask()
            return ""
        case "update-steps": return Updates.shared.answer
        case "playlists":
            return lib.playlists.map { "\($0.id)\t\($0.tracks.count)\t\($0.title)\t\($0.who?.name ?? "")" }.joined(
                separator: "\n")
        case "accounts":
            return lib.people.map {
                "\(Person($0.id) == lib.active ? "*" : " ")\t\(lib.signed.contains(Person($0.id)) ? "in" : "out")\t\($0.name)\t\($0.handle)"
            }.joined(separator: "\n")
        case "account":
            guard let q = Person.find(rest) else { return "!no such account: \(rest)" }
            lib.hand(to: q)
        case "home":
            guard let a = lib.active else { return "!nobody is signed in" }
            lib.open(.home(a))
        case "downloads": lib.open(.downloads)
        case "open":
            guard let u = URL(string: rest), lib.arrive(u, own: false) else {
                return "!not a link of YouTube Music: \(rest)"
            }
        case "remove-download":
            guard let n = Int(rest), lib.shown.indices.contains(n - 1) else {
                return "!remove-download NUMBER of the songs shown"
            }
            Shelf.shared.remove([lib.shown[n - 1].video], lib.undo)
        case "play-song":
            guard let n = Int(rest), lib.shown.indices.contains(n - 1), let s = lib.source else {
                return "!play-song NUMBER of the songs shown"
            }
            // As in the window: after one of a sifted list the whole list goes on.
            var all = lib.shown
            switch lib.screen {
            case .playlist(let id): all = lib.songs(id)
            case .disc(let d): all = lib.songs(d)
            case .artist(let a): all = lib.songs(a)
            default: break
            }
            p.play(lib.shown[n - 1], from: all, s)
        case "download-song":
            guard let n = Int(rest), lib.shown.indices.contains(n - 1) else {
                return "!download-song NUMBER of the songs shown"
            }
            Shelf.shared.want([lib.shown[n - 1]])
        case "albums":
            guard let a = lib.active else { return "!nobody is signed in" }
            lib.open(.albums(a))
        case "artists":
            guard let a = lib.active else { return "!nobody is signed in" }
            lib.open(.artists(a))
        case "podcasts":
            guard let a = lib.active else { return "!nobody is signed in" }
            lib.open(.podcasts(a))
        case "uploads":
            guard let a = lib.active, let l = lib.playlist(Playlist.uploads(a)) else { return "!nothing is uploaded" }
            lib.open(.playlist(l.id))
        case "speed":
            guard let v = Float(rest), Player.paces.contains(v) else {
                return "!speed " + Player.paces.map { "\($0)" }.joined(separator: ", ")
            }
            p.setPace(v)
        case "discs":
            return discs.enumerated().map { "\($0 + 1)\t\($1.id)\t\($1.title)\t\($1.sub)" }.joined(separator: "\n")
        case "album":
            guard let n = Int(rest), discs.indices.contains(n - 1) else { return "!album NUMBER of discs" }
            lib.open(.disc(discs[n - 1]))
        case "like", "dislike":
            guard let t = p.current, lib.active != nil else { return "!nothing plays" }
            lib.rate(t, w[0] == "like" ? .like : .dislike)
        case "repeat":
            guard let a = Again(rawValue: rest) else { return "!repeat off, all or one" }
            p.setAgain(a)
        case "sleep":
            let n = Double(rest) ?? 0
            guard rest == "off" || rest == "song" || (n.isFinite && n >= 1 && n <= 86400) else {
                return "!sleep off, song or SECONDS"
            }
            p.fallAsleep(
                rest == "off" ? nil : rest == "song" ? .song : .at(.now + n, minutes: Int((n / 60).rounded(.up))))
        case "mini" where rest == "away":
            guard Mini.shown else { return "!the small player is not there" }
            Mini.away()
        case "mini":
            guard Mini.alone || p.current != nil else { return "!nothing plays" }
            Mini.alone ? Mini.leave() : Mini.show(Desk.shared.shell.window)
        case "volume":
            guard let v = Double(rest), (0...100).contains(v) else { return "!volume 0-100" }
            p.loud(Float(v / 100))
        case "mute": p.muted.toggle()
        case "sort-albums":
            guard let s = Library.Shelved(rawValue: rest.capitalized) else {
                return "!sort-albums title, artist, newest or oldest"
            }
            lib.shelved = s
        case "queue":
            let n = w.dropFirst(2).compactMap { Int($0) }
            let l = p.coming
            switch w.count > 1 ? w[1] : "" {
            case "add":
                guard let i = n.first, lib.shown.indices.contains(i - 1) else { return "!queue add NUMBER" }
                guard p.current != nil else { return "!nothing plays: play-song \(i)" }
                lib.queued("Add to Queue") { p.queue([lib.shown[i - 1]]) }
            case "move":
                guard n.count == 2, l.indices.contains(n[0] - 1), l.indices.contains(n[1] - 1) else {
                    return "!queue move FROM TO"
                }
                lib.queued("Move in Queue") { p.moveQueue([n[0] - 1], n[1] > n[0] ? n[1] : n[1] - 1) }
            case "drop":
                guard let i = n.first, l.indices.contains(i - 1) else { return "!queue drop NUMBER" }
                lib.queued("Remove from Queue") { p.dropQueue([l[i - 1].id]) }
            default: return l.enumerated().map { "\($0 + 1)\t\($1.title)\t\($1.artist)" }.joined(separator: "\n")
            }
        case "lyrics":
            guard let l = lib.sung.lyrics else { return lib.sung.known ? "!it has no words" : "!not known yet" }
            return l.lines.map { "\($0.start.map { String(format: "%.2f", $0) } ?? "")\t\($0.text)" }.joined(
                separator: "\n") + "\n" + l.source
        case "side":
            guard rest == "off" || Side(rawValue: rest) != nil else { return "!side queue, lyrics or off" }
            lib.side = Side(rawValue: rest)
        case "library":
            lib.reach = .library
            lib.query = rest
        case "sift":
            guard lib.place != nil else { return "!there is no list to look through" }
            lib.reach = .here
            lib.query = rest
        case "arrange":
            guard case .playlist(let id) = lib.screen, w.count == 3, let n = Int(w[1]), let m = Int(w[2]),
                let l = lib.playlist(id)?.tracks, l.indices.contains(n - 1), m > 0, m <= l.count + 1
            else { return "!arrange NUMBER BEFORE" }
            guard l.map(\.id) == lib.shown.map(\.id) else { return "!it is sorted or sifted: sort none, sift" }
            lib.arrange([l[n - 1].id], before: m <= l.count ? l[m - 1].id : nil, in: id)
        case "cover":
            let x = rest.components(separatedBy: " = ")
            guard x.count == 2 else { return "!cover PLAYLIST = FILE" }
            guard let l = list(x[0]) else { return none(x[0]) }
            guard l.mine else { return "!\(l.title) is not one's own" }
            lib.cover(l, URL(filePath: x[1]))
        case "privacy":
            let x = rest.components(separatedBy: " = ")
            if x.count == 2, list(x[0]) == nil { return none(x[0]) }
            guard x.count == 2, let l = list(x[0]), l.mine,
                ["PRIVATE", "UNLISTED", "PUBLIC"].contains(x[1].uppercased())
            else { return "!privacy PLAYLIST = private|unlisted|public" }
            lib.show(l, to: x[1].uppercased())
        case "save":
            guard case .disc(let d) = lib.screen, !d.isAuto, let q = lib.sleeve(d).page?.disc else {
                return "!no album is shown"
            }
            lib.keep(q, !lib.keeps(q))
        case "subscribe":
            guard case .artist(let a) = lib.screen else { return "!no artist is shown" }
            lib.follow(a, lib.sheet(a).page?.about.face, !lib.follows(a))
        case "toggle": lib.playOrPause()
        case "next": p.next()
        case "previous": p.previous()
        case "stop": p.stop()
        case "shuffle" where ["on", "off"].contains(rest): p.setShuffle(rest == "on")
        case "seek":
            guard let s = Double(rest), s.isFinite, p.current != nil else {
                return "!seek: a number of seconds, while a song is on"
            }
            p.seek(s)
        case "sort":
            let key: String  // the name a list is sorted under
            switch lib.screen {
            case .playlist(let id): key = id
            case .artist: key = "artist"  // nosemgrep (a name, not a secret)
            case .search, .library: key = "search"  // nosemgrep (a name, not a secret)
            case .disc(let d): key = d.id
            case .downloads: key = "downloads"  // nosemgrep (a name, not a secret)
            default: return "!no songs are shown"
            }
            if rest == "none" {
                lib.sort(key, nil)
            } else {
                guard w.count > 1, let c = Column(rawValue: w[1]) else {
                    return "!sort: " + Column.allCases.map(\.rawValue).joined(separator: ", ") + " or none"
                }
                lib.sort(key, Sort(by: c, up: w.last != "down"))
            }
        case "songs":
            return lib.shown.enumerated().map {
                "\($0 + 1)\t\($1.id)\t\($1.title)\t\($1.artist)\t\($1.released ?? "")\t\($1.plays ?? 0)\t\($1.time)"
            }.joined(separator: "\n")
        case "suggestions":
            let id: String
            switch lib.screen {
            case .playlist(let p): id = p
            case .disc(let d) where !d.isAlbum: id = d.id
            default: return "!no playlist is shown"
            }
            let l = lib.offered(id)
            switch w.dropFirst().first {
            case nil:
                return
                    (l.enumerated().map {
                        "\($0 + 1)\t\($1.video)\t\($1.title)\t\($1.artist)\t\($1.released ?? "")\t\($1.plays ?? 0)\t\($1.time)"
                    } + lib.under(id).lists.map { "\($0.id)\t\($0.title)\t\($0.sub)" }).joined(separator: "\n")
            case "other": lib.suggestOthers(id)
            case let act? where ["play", "add"].contains(act):
                guard w.count == 3, let n = Int(w[2]), l.indices.contains(n - 1) else {
                    return "!suggestions \(act) NUMBER: \(l.count) are offered"
                }
                if act == "play" {
                    p.play(l[n - 1], from: [l[n - 1]], .offered(id))
                } else {
                    lib.add([l[n - 1]], to: id)
                }
            default: return "!suggestions [play NUMBER | add NUMBER | other]"
            }
        case "add":
            guard w.count > 2, let n = Int(w[1]), lib.shown.indices.contains(n - 1) else {
                return "!add NUMBER PLAYLIST"
            }
            let to = w.dropFirst(2).joined(separator: " ")
            guard let l = list(to) else { return none(to) }
            let t = lib.shown[n - 1]
            guard l.takes else { return "!\(l.title) is not one's own" }
            guard !lib.homes(t).contains(where: { $0.id == l.id }) else { return "!\(t.title) is in \(l.title)" }
            lib.add([t], to: l.id)
        case "remove":
            guard case .playlist(let id) = lib.screen, let n = Int(rest), lib.shown.indices.contains(n - 1) else {
                return "!remove: a number of the shown playlist"
            }
            guard lib.playlist(id)?.takes == true else { return "!it is not one's own" }
            lib.remove([lib.shown[n - 1].id], from: id)
        case "new":
            guard !rest.isEmpty else { return "!new TITLE" }
            lib.new()
            lib.named(rest)
        case "rename":
            let x = rest.components(separatedBy: " = ")
            guard x.count == 2 else { return "!rename PLAYLIST = TITLE" }
            guard let l = list(x[0]) else { return none(x[0]) }
            guard l.mine else { return "!\(l.title) is not one's own" }
            lib.naming = l.id
            lib.named(x[1])
        case "delete":
            // It cannot be taken back, so two of one name are not guessed between.
            let same = lib.playlists.filter {
                $0.id == rest || $0.title.localizedCaseInsensitiveCompare(rest) == .orderedSame
            }.filter { $0.mine && !lib.isNew($0) }
            guard let l = same.first else { return none(rest) }
            guard same.count == 1 else {
                return "!several are called so, give the id: "
                    + same.map { "\($0.id) (\($0.tracks.count) songs, \($0.who?.name ?? ""))" }.joined(separator: ", ")
            }
            lib.delete(l)
        case "aside":
            guard let l = list(rest) else { return none(rest) }
            lib.aside(.playlist(l.id), name: l.title)
        case "download":
            let l = rest == "all" ? lib.playlists.filter(\.mine).flatMap(\.tracks) : list(rest)?.tracks
            guard let l else { return none(rest) }
            Shelf.shared.want(Shelf.shared.missing(l))
        case "files":
            return
                "\(Shelf.shared.have.count) in \(Shelf.folder.path), \(Shelf.shared.waiting.count) waiting, \(Shelf.shared.failed.count) refused"
        case "play":
            // A title may end in a number.
            let whole = lib.playlists.contains { $0.title.localizedCaseInsensitiveCompare(rest) == .orderedSame }
            let n = w.count > 2 && !whole && list(rest) == nil ? Int(w.last!) : nil
            let name = n == nil ? rest : w[1..<(w.count - 1)].joined(separator: " ")
            guard let l = list(name) else { return none(name) }
            let s = lib.songs(l.id)
            if let n {
                guard s.indices.contains(n - 1) else { return "!it has \(s.count) songs" }
                p.play(s[n - 1], from: s, .playlist(l.id))
            } else {
                p.play(all: s, .playlist(l.id), shuffled: p.shuffle)
            }
        case "show":
            guard let l = list(rest) else { return none(rest) }
            lib.open(.playlist(l.id))
        case "search": lib.search(rest)
        case "artist":
            guard
                let a = lib.find(lib.screen).artists.first(where: {
                    $0.artist.name.localizedCaseInsensitiveContains(rest)
                })
            else { return "!not among the artists found" }
            lib.open(.artist(a.artist))
        case "full":
            if rest == "off" {
                lib.whole = nil
            } else if rest == "song" {
                guard p.current != nil else { return "!nothing plays" }
                lib.whole = .song
            } else {
                guard let l = list(rest) else { return none(rest) }
                lib.open(.playlist(l.id))
                lib.whole = .playlist(l.id)
            }
        case "log" where ["", "on", "off"].contains(rest):
            if !rest.isEmpty { p.journal.turn(rest == "on", at: p.place.seconds) }
            return Journal.on ? "on" : "off"
        case "save-songs" where ["", "on", "off"].contains(rest):
            if !rest.isEmpty { Shelf.byItself = rest == "on" }
            return Shelf.byItself ? "on" : "off"
        case "save-added" where ["", "on", "off"].contains(rest):
            if !rest.isEmpty { Library.saves = rest == "on" }
            return Library.saves ? "on" : "off"
        case "artist-language":
            let l = rest.lowercased().split { " ,".contains($0) }.map(String.init)
            if l == ["default"] {
                YouTube.tongues = nil
            } else if !l.isEmpty {
                guard l.count < 4, l.allSatisfy({ Locale.LanguageCode($0).isISOLanguage }) else {
                    return "!artist-language: up to three codes of languages (ru uk en), or default"
                }
                YouTube.tongues = l
            }
            if !l.isEmpty { lib.refresh(asked: true) }
            return YouTube.tongues?.joined(separator: " ") ?? "default"
        case "genres" where ["", "on", "off"].contains(rest):
            if !rest.isEmpty {
                Genres.on = rest == "on"
                if Genres.on { Genres.shared.want(lib.playlists.filter(\.mine).flatMap(\.tracks)) }
            }
            return Genres.on ? "on" : "off"
        default: return "!unknown: \(w.first ?? "")\n" + help
        }
        return status
    }
    /// How it stands now.
    private static var status: String {
        let p = lib.player
        let o: [String: Any] = [
            "song": p.current?.title ?? "", "artist": p.current?.artist ?? "", "id": p.current?.id ?? "",
            "playing": p.playing, "position": (p.place.seconds * 100).rounded() / 100, "length": p.place.length,
            "sounding": p.sounding, "kbps": p.kbps,
            "speed": p.current?.episode == nil ? 1 : p.pace, "shuffle": p.shuffle, "repeat": p.again.rawValue,
            "volume": p.muted ? 0 : Int((p.volume * 100).rounded()),
            "like": p.current.map { l in
                switch lib.liking(l) {
                case .like: "like"
                case .dislike: "dislike"
                case .none: "none"
                }
            } ?? "", "account": lib.active?.name ?? "", "left": p.left, "fault": p.fault ?? "",
            "trouble": p.trouble?.report ?? "", "libraryFault": lib.fault ?? "", "notice": lib.notice ?? "",
            "shown": lib.shown.count, "loading": p.loading,
            "sleep": p.sleep.map { s in if case .at(let d, _) = s { d.formatted(.iso8601) } else { "song" } } ?? "off",
            "mini": Mini.shown, "alone": Mini.alone, "whole": lib.whole.map { $0 == .song ? "song" : "playlist" } ?? "",
            "queued": p.queued.map(\.title), "busy": lib.busy || lib.coming, "coming": lib.coming,
        ]
        return String(
            decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]))
                ?? Data(), as: UTF8.self)
    }
}
