import SwiftUI

extension Library {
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
    func rate(_ t: Track, _ l: Liking, _ p: Person) {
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
                : "\(t.title) was not \(l == .like ? "liked" : "disliked").",
            p, back: { [self] in if ratings[k] == l { ratings[k] = old } }  // else it has been rated anew meanwhile
        ) { [self] in
            try await YouTube.shared.rate(t.video, l, p)
            done(id) { put(&$0, l == .like) }
            if l == .like { Shelf.shared.come([t]) }
        }
        undo.registerUndo(withTarget: self) { me in me.rate(t, old, p) }
        undo.setActionName(l == .like ? "Like" : l == .dislike ? "Dislike" : "Remove Like")
    }
    func keeps(_ d: Disc, _ who: Person? = nil) -> Bool {
        guard let active = who ?? active else { return false }
        if d.isShow { return has[active]?.casts.contains(d) == true }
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
        let id = Playlist.kept(list, p)
        func album(_ on: Bool) {
            withAnimation(Motion.move) {
                if d.isShow {
                    has[p, default: Has()].casts.removeAll { $0 == d }
                    // after YouTube's own lists of episodes
                    if on, let n = has[p]?.casts.prefix(while: \.isAuto).count { has[p]?.casts.insert(d, at: n) }
                    return
                }
                has[p, default: Has()].albums.removeAll { $0 == d || $0.list == list }
                if on { has[p]?.albums.insert(d, at: 0) }
            }
            keepHas()
        }
        player.journal.note(on ? "save" : "unsave", ["title": d.title, "id": d.id])
        if d.isAlbum || d.isShow {
            album(on)
        } else if on {
            playlists.append(
                Playlist(id: id, title: d.title, art: d.art, tracks: sleeve(d).page?.songs ?? [], who: p, own: false))
        } else {
            withAnimation(Motion.move) { playlists.removeAll { $0.id == id } }
        }
        if !on { tidy() }
        change(
            "\(d.title) was not \(on ? "added to" : "removed from") the library.", p,
            back: { if d.isAlbum || d.isShow { album(!on) } }
        ) { [self] in
            try await YouTube.shared.keep(list, on, p)
            if !d.isAlbum, !d.isShow {
                if on, let q = playlist(id) { sure.append(q) } else { sure.removeAll { $0.id == id } }
                keep()
            }
        }
        undo.registerUndo(withTarget: self) { me in me.keep(d, !on, p) }
        undo.setActionName(on ? "Add to Library" : "Remove from Library")
    }
    /// One's own songs off YouTube Music, asked about before: nothing brings them back.
    func unload(_ songs: [Track]) {
        for t in songs {
            // Found by a search or lying on the disk it does not name its list.
            guard let k = t.upload,
                let l = playlists.first(where: { l in l.isUploads && l.tracks.contains { $0.video == t.video } }),
                let p = l.who
            else { continue }
            let id = l.id
            set(id) { $0.removeAll { $0.video == t.video } }
            change("\(t.title) was not deleted.", p) { [self] in
                try await YouTube.shared.unload(k, p)
                done(id) { $0.removeAll { $0.video == t.video } }
                lose(t.video)
            }
        }
        picked.subtract(songs.map(\.id))
    }
    func follows(_ a: Artist) -> Bool {
        guard let active, let id = a.id else { return false }
        return has[active]?.stars.contains { $0.artist.id == id } == true
    }
    func follow(_ a: Artist, _ art: String?, _ on: Bool, _ who: Person? = nil) {
        guard let p = who ?? active, let id = a.id else { return }
        func star(_ on: Bool) {
            withAnimation(Motion.move) {
                has[p, default: Has()].stars.removeAll { $0.artist.id == id }
                if on {
                    has[p]?.stars.append(Star(artist: a, art: art))
                    has[p]?.stars.sort { $0.artist.name.localizedStandardCompare($1.artist.name) == .orderedAscending }
                }
            }
            keepHas()
        }
        player.journal.note(on ? "subscribe" : "unsubscribe", ["artist": a.name, "id": id])
        star(on)
        change("\(a.name) was not \(on ? "subscribed" : "unsubscribed") to.", p, back: { star(!on) }) {
            try await YouTube.shared.follow(id, on, p)
        }
        undo.registerUndo(withTarget: self) { me in me.follow(a, art, !on, p) }
        undo.setActionName(on ? "Subscribe" : "Unsubscribe")
    }

    /// What YouTube says of a song, unless one has said something else meanwhile.
    func learned(_ video: String, _ l: Liking, _ p: Person, was: Liking?) {
        if ratings[key(video, p)] == was { ratings[key(video, p)] = l }
    }
    func feed(_ p: Person, _ f: Front) { if feeds[p] !== f { feeds[p] = f } }
}
