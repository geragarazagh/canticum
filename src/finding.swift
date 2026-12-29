import SwiftUI

/// What was found for some words; kept while a tab leads to it, so that coming back finds it as it was.
@MainActor @Observable final class Find {
    fileprivate(set) var artists: [ArtistPage] = []
    fileprivate(set) var discs: [Disc] = []
    fileprivate(set) var lists: [Disc] = []  // playlists of other people
    fileprivate(set) var songs: [Track] = []
    var fault: String?
    fileprivate(set) var searching = false
    @ObservationIgnored var work: Task<Void, Never>?
}
/// An artist's page as it comes in.
@MainActor @Observable final class Sheet {
    fileprivate(set) var page: ArtistPage?
    var fault: String?
    fileprivate(set) var opened = false  // it has all its songs, or no more will come
    fileprivate(set) var short: String?  // why some of them are missing
    enum Tab: String, CaseIterable {
        case songs = "Songs"
        case albums = "Albums"
        case singles = "Singles & EPs"
    }
    var tab = Tab.songs
    @ObservationIgnored var work: Task<Void, Never>?
}

/// An album's page, or that of a playlist of somebody else's, as it comes in.
@MainActor @Observable final class Sleeve {
    fileprivate(set) var page: DiscPage?
    var fault: String?
    fileprivate(set) var opened = false
    fileprivate(set) var short: String?
    fileprivate(set) var cut: String?  // why the next episodes did not come
    @ObservationIgnored var work: Task<Void, Never>?
}
extension Library {
    /// Gone from YouTube Music: what was found holds a copy of its own.
    func lose(_ video: String) { for f in finds.values { f.songs.removeAll { $0.video == video } } }
    private func part(_ l: [Track], _ s: Sheet, _ a: Artist) {
        s.page?.songs = facts.fill(
            l.map {
                var t = $0
                t.entry = nil
                return t
            })
        player.follow(songs(a), .artist(a.id ?? a.name))
    }
    func load(_ a: Artist) {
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
    func lookUp() {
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
                    } else {
                        try await YouTube.shared.search(
                            q, casts: active.flatMap { has[$0]?.casts.contains { !$0.isAuto } } == true)
                    }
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
    private static let pages = AppFolder.url.appending(path: "Pages")
    private static func shelved(_ d: Disc) -> DiscPage? {
        Disk.read(DiscPage.self, pages.appending(path: d.id + ".json"))
    }
    /// The albums that lie on the disk, saved to the library or not: the search in it finds them.
    private func laidBy() -> [Disc] {
        laidPages.filter { p in keeps(p.disc) || p.songs.contains { Shelf.shared.have[$0.video] != nil } }.map { p in
            var d = p.disc
            if d.sub.isEmpty { d.sub = p.artists.map(\.name).joined(separator: ", ") }
            return d
        }
    }
    var laidPages: [DiscPage] {
        if let paged { return paged }
        let l = ((try? FileManager.default.contentsOfDirectory(at: Self.pages, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.contains(".damaged.") }
            .compactMap { Disk.read(DiscPage.self, $0) }
        paged = l
        return l
    }
    func put(_ p: DiscPage, _ d: Disc) {
        paged = nil
        Disk.write(p, Self.pages.appending(path: d.id + ".json"))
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
    func load(_ d: Disc) {
        let s = sleeves[d] ?? Sleeve()
        sleeves[d] = s
        // one that lies on the disk is there at once, and without the internet
        if s.page == nil { s.page = Self.shelved(d) }
        s.fault = nil
        s.short = nil
        s.opened = false
        if !d.isAlbum, !d.isCast { suggest(d.id, who: nil, anew: true) }
        s.work?.cancel()
        s.work = Task {
            do {
                // A guest is not shown a playlist only its keeper may see.
                // YouTube's own lists of episodes are an account's; how far a podcast was heard is told to it as well.
                var who = d.isAuto || (d.isShow && active.flatMap { has[$0]?.records } == true) ? active : nil
                var p: DiscPage
                do { p = try await YouTube.shared.disc(d, who: who) } catch let f as Fault {
                    guard !d.isAlbum, who == nil, let active, f.grave else { throw f }
                    who = active
                    p = try await YouTube.shared.disc(d, who: active)
                }
                guard !Task.isCancelled else { return }
                // Read anew, as many of its episodes as were there: the list does not fall to twenty.
                if d.isCast, let there = s.page?.songs.count {
                    for _ in 0..<20 {
                        guard p.songs.count < there, let key = p.more else { break }
                        let n = try await YouTube.shared.episodes(key, of: p, who: who)
                        let have = Set(p.songs.map(\.video))
                        p.songs += n.songs.filter { !have.contains($0.video) }
                        p.more = n.more
                    }
                    guard !Task.isCancelled else { return }
                    s.cut = nil
                }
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
                if !d.isAlbum, !d.isCast {
                    await facts.years(s.page?.songs ?? []) { [self] in
                        if !Task.isCancelled, let l = s.page?.songs { s.page?.songs = facts.fill(l) }
                    }
                }
            } catch is Podcast {
                guard !Task.isCancelled else { return }
                let show = Screen.disc(Disc(id: "MPSP" + d.bare, title: d.title, art: d.art))
                let here = screen == .disc(d)
                nav.change({ $0 == .disc(d) ? show : $0 }, or: fresh)
                if here { shown(show) }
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
    /// The next episodes of a podcast, once the end of those shown is near.
    /// While words are looked for in the list it is so read to its end, or they would be looked for in a part of it.
    func moreEpisodes(_ d: Disc, again: Bool = false) {
        if again { sleeves[d]?.cut = nil }
        guard let s = sleeves[d], s.opened, s.cut == nil, let p = s.page, let key = p.more else { return }
        s.opened = false
        let who = d.isAuto || active.flatMap { has[$0]?.records } == true ? active : nil
        s.work = Task {
            do {
                let n = try await YouTube.shared.episodes(key, of: p, who: who)
                guard !Task.isCancelled, let now = s.page?.songs else { return }
                let have = Set(now.map(\.video))
                let new = n.songs.filter { !have.contains($0.video) }
                s.page?.more = new.isEmpty ? nil : n.more  // a page with nothing new in it is the end
                part(now + new, s, d)
            } catch { if !Task.isCancelled { s.cut = error.localizedDescription } }
            if !Task.isCancelled { s.opened = true }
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
            reveal = t.id
        case .files?:
            open(.downloads)
            picked = [t.id]
            reveal = t.id
        default: break
        }
    }
}
