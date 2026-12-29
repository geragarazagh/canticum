import SwiftUI

extension Library {
    // MARK: changing

    /// Something to be changed at YouTube, in the name of `p`. `what` is said of it if it fails, and `back` takes it
    /// off the screen again, where the playlists themselves (`arrived`) are not all of it.
    func change(
        _ what: String, _ p: Person?, back: @escaping @MainActor () -> Void = {},
        _ work: @escaping @MainActor () async throws -> Void
    ) {
        changes.make(what, line: p?.id ?? "", back: back) { [self] in
            defer { changed = .now }
            try await work()
        }
    }
    /// The last change of a row has its answer.
    func arrived(failed l: [Changes.Failure]) {
        if !l.isEmpty {
            // The screen goes back to what YouTube has, and each is told.
            playlists = dressed(sure)
            followAll()
            tell(Self.told(l.map(\.told)))
        }
        // The truth is read again: the new places' ids, the save tokens, and whatever did not go through.
        refresh()
    }
    static func told(_ l: [String]) -> String {
        l.prefix(8).joined(separator: "\n") + (l.count > 8 ? "\nAnd \(l.count - 8) more." : "")
    }
    /// Before the app closes: everything changed has reached YouTube (nil), or what has not.
    func settled() async -> String? {
        closing = true
        defer { closing = false }
        let l = await changes.settle(within: 30)
        remember()
        return l.isEmpty ? nil : Self.told(l)
    }

    func set(_ id: String, _ f: (inout [Track]) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.move) { f(&playlists[i].tracks) }
        player.follow(songs(id), .playlist(id))
    }
    func done(_ id: String, _ f: (inout [Track]) -> Void) {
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
        player.rename(t, entry)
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
        get { settings.bool(forKey: "saves") }
        set { settings.set(newValue, forKey: "saves") }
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
            change("\(t.title) was not added to \(p.title).", p.who) { [self] in
                let entry = try await YouTube.shared.add(t.video, to: id, owner(id))
                added.insert(settle(t, entry, id))
                done(id) {
                    var t = t
                    t.entry = entry
                    $0.append(t)
                }
                Shelf.shared.come([t])
            }
        }
        undo.registerUndo(withTarget: self) { me in me.remove(Set(new.map(me.now)), from: id) }
        undo.setActionName("Add to \(p.title)")
        // The last of the songs offered is taken: others come by themselves, as on YouTube Music's own page.
        if !under(id).songs.isEmpty, offered(id).isEmpty { suggestOthers(id) }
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
            change("\(t.title) was not removed from \(p.title).", p.who) { [self] in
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
            change("\(t.title) was not put back into \(name).", playlist(id)?.who) { [self] in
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
            change("\(t.title) was not moved in \(p.title).", p.who) { [self] in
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

    // MARK: the playlists themselves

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
        change("The playlist \(title) was not made.", who, back: { [self] in forget(mine) }) { [self] in
            let id = try await YouTube.shared.create(title, who)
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
        change("\(old) was not renamed.", playlists[i].who) { [self] in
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
        change("Who can see \(p.title) was not changed.", p.who) { [self] in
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
        change("The cover of \(p.title) was not changed.", p.who) { [self] in
            let who = try owner(id)
            let file = new.file
            let data = new.data
            guard
                let d = await Task.detached(operation: {
                    data.flatMap(Pictures.square(data:)) ?? file.flatMap(Pictures.square)
                }).value
            else { throw Fault.refused("This file is not a picture.") }
            // A cover of one's own that is there now is taken first, as big as YouTube still gives it; without it
            // nothing is replaced, for it could not be put back. The one YouTube makes of the songs cannot be: it has
            // no key for that.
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
        change("The playlist \(p.title) was not deleted.", p.who) { [self] in
            try await YouTube.shared.delete(p.id, p.who ?? owner(p.id))
            sure.removeAll { $0.id == p.id }
            keep()
        }
    }
    func forget(_ id: String) {
        playlists.removeAll { $0.id == id }
        sorts[id] = nil
        player.rounds.forget(id)
        tidy()
        remember()
    }

    /// A change of the queue, undone by ⌘Z like any other.
    func queued(_ name: String, _ f: () -> Void) {
        let was = player.line.edit(player.current)
        let ids = player.coming.map(\.id)
        f()
        guard ids != player.coming.map(\.id) else { return }
        undo.registerUndo(withTarget: self) { me in me.queued(name) { me.player.putBack(was) } }
        undo.setActionName(name)
    }
}
