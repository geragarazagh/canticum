import SwiftUI

extension Library {
    // MARK: reading

    /// `asked`: it was pressed, so what is open is read anew and a trouble already told is told again.
    func refresh(asked: Bool = false) {
        if asked {
            told = []
            player.forgive()
            switch screen {
            case .artist(let a): load(a)
            case .search(let q), .library(let q): ask(q)
            case .disc(let d): load(d)
            case .home(let p): front(p, anew: true)
            case .playlist(let id): if let p = playlist(id) { suggest(p, anew: true) }
            default: break
            }
        }
        guard !changing, !signed.isEmpty else { return }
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
            let odd = Odd()
            var fresh: [Playlist] = []
            for p in people.map({ Person($0.id) }) {
                // One Google has signed out keeps what is known of it until it is signed in anew.
                guard signed.contains(p) else {
                    fresh += sure.filter { $0.who == p }
                    continue
                }
                do {
                    // For a few seconds after a change YouTube may still give the list as it was (seen 2026-12-25: a
                    // song taken out came back on the screen). So a list that disagrees soon after a change made here
                    // is asked for again before it is believed.
                    let old = sure.filter { $0.who == p }
                    var l = try await read(p, all, odd)
                    for _ in 0..<3
                    where changed > .now - 20 && !changing
                        && (places(l) != places(old) || names(l) != names(old))
                    {
                        try await Task.sleep(for: .seconds(3))
                        l = try await read(p, all, odd)
                    }
                    fresh += l
                    if why == nil { why = await odd.fault }
                } catch is CancellationError { return } catch {
                    why = why ?? error
                    fresh += sure.filter { $0.who == p }
                }  // one account's trouble does not empty another's lists
                if Task.isCancelled { return }
            }
            // Something was changed meanwhile, or it has just reached YouTube: what came is already old.
            guard !changing else { return }
            if changed > start {
                wanted = wanted ?? false
                return
            }
            // An account just signed in whose lists did not all come: they stand there, and it is asked again.
            let part = playlists.filter { p in
                p.who.map { w in filling.contains(w) && !fresh.contains { $0.who == w } } == true
            }
            filling = Set(part.compactMap(\.who))
            // A song new in one's playlists, wherever it was added, is saved to the disk by itself where that is asked
            // for (`Shelf.byItself`); those there before wait for the button.
            // (One without its size has not been read yet.)
            let had = Set(sure.filter { $0.size != nil || !$0.tracks.isEmpty }.map(\.id))
            let before = Set(sure.flatMap(\.tracks).map(\.video))
            let new = fresh.filter { $0.takes && had.contains($0.id) }.flatMap(\.tracks).filter {
                !before.contains($0.video)
            }
            if !new.isEmpty { Shelf.shared.come(new) }
            let old = places(playlists)
            // Liked or unliked elsewhere (a phone, the site): the mark set here before is no longer true.
            // Not soon after a change made here: YouTube may still tell the old ones. Episodes do not stand in that list.
            for l in fresh where l.isLiked && changed < .now - 120 {
                guard let p = l.who, let o = sure.first(where: { $0.id == l.id }) else { continue }
                let was = o.tracks.filter { $0.episode == nil }.map(\.video)
                for v in Set(was).symmetricDifference(l.tracks.map(\.video)) {
                    ratings[key(v, p)] = nil
                }
            }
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
            if case .playlist(let id) = screen, let p = playlist(id), !p.tracks.isEmpty { suggest(p) }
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
    func tell(_ f: Fault) {
        if case .signedOut(let p?) = f { signed.remove(p) }
        player.trouble = Trouble(f)
    }
    /// A playlist that is no more leaves every tab and every way back.
    func tidy() {
        let there = Set(playlists.map(\.id))
        kept.removeAll { !there.contains($0) }
        let was = screen
        nav.change({ $0 == .nowhere ? fresh : stands($0) ? $0 : nil }, or: fresh)
        if screen != was { shown(screen) }
    }
    private func stands(_ s: Screen) -> Bool {
        switch s {
        case .playlist(let id): playlists.contains { $0.id == id }
        case .home(let p), .albums(let p), .artists(let p), .podcasts(let p): people.contains { $0.id == p.id }
        default: true
        }
    }
    private func read(_ p: Person, _ all: Bool, _ odd: Odd) async throws -> [Playlist] {
        let y = YouTube.shared
        let known = Dictionary(sure.filter { $0.who == p }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let start = Date.now
        async let albums = y.albums(p)
        async let stars = y.stars(p)
        async let records = y.records(p)
        async let shows = y.shows(p)
        // Seldom changed, and a long list of them is many questions: with the long lists, once an hour or when asked.
        async let uploads = all ? y.uploads(p) : nil
        var l = try await y.playlists(p)
        // The first time they are shown before their songs have come.
        if known.isEmpty, !changing, !Task.isCancelled {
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
                    var left = 2
                    while true {
                        do {
                            let t = try await y.tracks(
                                of: q.id, who: p, known: all ? [] : old?.tracks ?? [], size: old?.size,
                                head: { j in await seen.put(YouTube.privacy(j), YouTube.size(j)) })
                            return (i, t, await seen.privacy, await seen.size)
                        } catch let f as Fault {
                            // One that cannot be read (somebody else's, closed since; a form not known here) stands
                            // as it was and does not hold up the others.
                            switch f {
                            case .refused, .changed:
                                if q.own != false || q.isLiked { await odd.put(f) }  // one's own: that is told
                                return (i, old?.tracks ?? [], old?.privacy, old?.size)
                            // One late answer among a hundred does not cost all the others.
                            case .offline, .slow, .unwell:
                                guard left > 0 else { throw f }
                                left -= 1
                                try await Task.sleep(for: .seconds(2))
                            default: throw f
                            }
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
        let up = Playlist.uploads(p)
        if let t = try? await uploads ?? nil {
            if !t.isEmpty {
                l.append(
                    Playlist(
                        id: up, title: "Uploads", art: nil, tracks: t, who: p, own: false, size: "\(t.count) songs"))
            }
        } else if let old = known[up] {
            l.append(old)
        }
        // The rest of the library does not hold the playlists up: what of it did not come stays as it was.
        var h = has[p] ?? Has()
        if let a = try? await albums { h.albums = a }
        if let s = try? await stars { h.stars = s }
        if let r = try? await records { h.records = r }
        if let s = try? await shows { h.casts = s }
        // So soon after a change YouTube may still tell the old ones.
        if !changing, changed < start - 20, !Task.isCancelled, has[p] != h {
            has[p] = h
            keepHas()
        }
        return l
    }
    /// What was wrong with a playlist that did not hold up the others.
    private actor Odd {
        private(set) var fault: Fault?
        func put(_ f: Fault) { fault = fault ?? f }
    }
    private actor Seen {
        var privacy: String?, size: String?
        func put(_ p: String?, _ s: String?) {
            privacy = p
            size = s
        }
    }
    func keepHas() {
        Disk.write(Dictionary(uniqueKeysWithValues: has.map { ($0.key.id, $0.value) }), hasFile)
    }
    private func names(_ l: [Playlist]) -> [String] {
        l.sorted { $0.id < $1.id }.map { $0.title + " " + ($0.privacy ?? "") }
    }
    /// Liked Music by its songs alone: the number of a place there is YouTube's own business.
    private func places(_ l: [Playlist]) -> [[String]] {
        l.sorted { $0.id < $1.id }.map { p in [p.id] + p.tracks.map { p.isLiked ? $0.video : $0.id } }
    }
    func keep() { Disk.write(sure, file) }
    /// In one's own order, a new one at the end, and with what is known of each song.
    func dressed(_ l: [Playlist]) -> [Playlist] {
        let at = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return l.enumerated().sorted {
            (at[$0.element.id] ?? 1000 + $0.offset) < (at[$1.element.id] ?? 1000 + $1.offset)
        }.map {
            var p = $0.element
            p.tracks = facts.fill(p.tracks)
            return p
        }
    }
    func learn() {
        // Of what is on the screen: a library of thousands is not asked about in one go.
        // Of one's own uploads YouTube knows no more than they say themselves.
        guard case .playlist(let id) = screen, let l = playlist(id), !l.isUploads, case let more = under(id).songs,
            !l.tracks.isEmpty || !more.isEmpty
        else { return }
        Genres.shared.want(l.tracks)
        facts.read(l.tracks + more) { [self] in
            filled(id)
            if let i = playlists.firstIndex(where: { $0.id == id }), case let t = facts.fill(playlists[i].tracks),
                t != playlists[i].tracks
            {
                playlists[i].tracks = t
                player.follow(songs(id), .playlist(id))
            }
        }
    }
}
