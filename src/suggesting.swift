import SwiftUI

/// What YouTube Music puts under a playlist, as it comes in: songs that would go with it, under one's own alone, and
/// playlists like it.
@MainActor @Observable final class Under {
    fileprivate(set) var songs: [Track] = []
    fileprivate(set) var lists: [Disc] = []
    fileprivate(set) var loading = false
    @ObservationIgnored fileprivate var again: String?  // the key to other songs
    @ObservationIgnored fileprivate var read = Date.distantPast
    @ObservationIgnored fileprivate var work: Task<Void, Never>?
}

extension Library {
    /// By the playlist's id in the library, or by its address where it is not kept there.
    func under(_ id: String) -> Under { unders[id] ?? Under() }
    /// The songs offered that do not stand in the playlist yet: one that was added is seen there and not here, and is
    /// here again when the adding is undone.
    func offered(_ id: String) -> [Track] {
        under(id).songs.filter { t in !homes(t).contains { $0.id == id } }
    }
    /// Read when the playlist is looked at, and anew after half an hour or when asked. Nothing is said if it does not
    /// come: the playlist is whole without it.
    func suggest(_ id: String, who: Person?, anew: Bool = false) {
        let u = unders[id] ?? Under()
        unders[id] = u
        guard anew || (!u.loading && u.read < .now - 1800) else { return }
        let bare = playlist(id)?.tracks.isEmpty == true
        u.work?.cancel()
        u.loading = true
        u.work = Task {
            defer { if !Task.isCancelled { u.loading = false } }
            do {
                let y = YouTube.shared
                let first = try await y.under(id, who: who)
                guard !Task.isCancelled else { return }
                u.songs = facts.fill(first.songs)
                u.again = first.again
                // An empty playlist is offered nothing, or what everybody hears: once it has songs it is asked again.
                u.read = bare ? .distantPast : .now
                learn()
                var lists = first.lists
                if lists.isEmpty, let n = first.next { lists = try await y.under(more: n, who: who).lists }
                if !Task.isCancelled { u.lists = lists }
            } catch {}
        }
    }
    func suggest(_ p: Playlist, anew: Bool = false) {
        // YouTube Music has nothing under Liked Music (asked 2026-12-29).
        guard !p.isLiked, !p.isUploads, !isNew(p), let who = p.who, signed.contains(who) else { return }
        suggest(p.id, who: who, anew: anew)
    }
    /// Other songs in place of those offered.
    func suggestOthers(_ id: String) {
        guard let u = unders[id], !u.loading, let k = u.again, let who = playlist(id)?.who else { return }
        u.loading = true
        u.work = Task {
            defer { if !Task.isCancelled { u.loading = false } }
            do {
                let n = try await YouTube.shared.under(more: k, who: who)
                guard !Task.isCancelled, !n.songs.isEmpty else { return }
                let gone = Set(u.songs.map(\.id))
                picked = picked.subtracting(gone)
                u.songs = facts.fill(n.songs)
                u.again = n.again ?? k
                learn()
            } catch { if !Task.isCancelled { Word.shared.say(error.localizedDescription) } }
        }
    }
    /// The songs offered, with what has been learnt of them.
    func filled(_ id: String) {
        guard let u = unders[id], case let l = facts.fill(u.songs), l != u.songs else { return }
        u.songs = l
    }
}
