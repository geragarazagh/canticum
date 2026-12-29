import Foundation

/// What comes after what. A list is playing (`list`); its songs go in some order (`order`), and the present song stands
/// at one place of it (`at`), or beside it, when it was queued or found by a search. Songs queued by hand (`queued`)
/// come before the order goes on.
///
/// What must stay true, whatever is done (`fault` says what is not, for the checks):
/// - no song is coming twice, though the list, and what has been played, may hold one more than once;
/// - `at` is a place of `order`, or -1: before its first song.
struct Queue {
    private(set) var list: [Track] = []  // as the window shows it
    private(set) var order: [Track] = []
    private(set) var at = 0
    private(set) var queued: [Track] = []
    /// Queued by hand, wherever such a song stands now.
    private var added: Set<String> = []
    /// Songs of the list that do not go in its order: taken out by hand, or standing in the queue.
    private var out: Set<String> = []
    /// Put in order by hand: then it is all one line, and a sort of the list does not undo it.
    private(set) var byHand = false

    /// Everything that comes after the present song.
    var coming: [Track] { queued + ahead }
    var ahead: ArraySlice<Track> { order.isEmpty ? [] : order[min(order.count, max(0, at + 1))...] }
    /// The song of the order where it stands: the present one, or the one it will go on from.
    var here: Track? { order.indices.contains(at) ? order[at] : nil }
    func next(where fine: (Track) -> Bool) -> Int? { order.indices.first { $0 > at && fine(order[$0]) } }
    func last(before n: Int, where fine: (Track) -> Bool) -> Int? { order.indices.last { $0 < n && fine(order[$0]) } }
    var fault: String? {
        if Set(coming.map(\.id)).count != coming.count { return "a song is coming twice" }
        if !order.isEmpty, !(-1..<order.count).contains(at) { return "the place \(at) of \(order.count)" }
        return nil
    }

    // MARK: a list begins

    /// `dealt`: the same songs in the order of the shuffle, `t` the first; nil: they go as they stand.
    mutating func begin(_ songs: [Track], with t: Track, dealt: [Track]?) {
        list = songs
        renew(but: t)
        order = laid(dealt ?? songs, t)
        at = dealt == nil ? place(of: t) ?? 0 : 0
    }
    /// The shuffle is switched on or off in the middle: the song goes on, what follows is laid anew.
    mutating func reorder(dealt: [Track]?, with current: Track?) {
        let h = here
        renew(but: current)
        // One that plays beside the order has had its turn.
        if let current, current.id != h?.id { out.insert(current.id) }
        order = laid(dealt ?? list, h)
        at = h.flatMap(place) ?? -1
    }
    /// «Repeat All»: once more from the start, with nothing of what was done by hand.
    mutating func beginAgain(_ l: [Track], with t: Track) {
        order = l
        at = place(of: t) ?? 0
        byHand = false
        out = []
        added = []
    }
    /// The order is about to be made anew: what was queued by hand and has not sounded stays queued, wherever it was
    /// drawn to.
    private mutating func renew(but t: Track?) {
        if byHand {
            let had = Set(queued.map(\.id))
            queued += ahead.filter { added.contains($0.id) && !had.contains($0.id) }
        }
        queued.removeAll { $0.id == t?.id }
        byHand = false
        out = Set(queued.map(\.id))
        added = out
    }
    private func laid(_ l: [Track], _ but: Track?) -> [Track] { l.filter { !out.contains($0.id) || $0.id == but?.id } }
    private func place(of t: Track) -> Int? { order.firstIndex { $0.id == t.id } }

    // MARK: going along it

    mutating func go(to i: Int) { at = i }
    mutating func pop() -> Track? { queued.isEmpty ? nil : queued.removeFirst() }
    /// A song of the queue at once: those before it are passed over. True: it was a queued one, and stands beside the
    /// order; nil: it is not coming.
    mutating func jump(to t: Track) -> Bool? {
        guard let i = coming.firstIndex(where: { $0.id == t.id }) else { return nil }
        if i < queued.count {
            queued.removeFirst(i + 1)
            return true
        }
        at += 1 + i - queued.count
        queued = []
        return false
    }
    /// A song found by a search plays beside the order.
    mutating func beside(_ t: Track) { queued.removeAll { $0.id == t.id } }

    // MARK: by hand

    mutating func playNext(_ songs: [Track], after current: Track?) { queued = lift(songs, current) + queued }
    /// After what was queued before it, ahead of the rest of the list.
    mutating func add(_ songs: [Track], after current: Track?) {
        let l = lift(songs, current)
        guard byHand else {
            queued += l
            return
        }
        let i = order.indices.last { $0 > at && added.contains(order[$0].id) } ?? at
        order.insert(contentsOf: l, at: min(order.count, max(0, i + 1)))
    }
    /// A song that was coming anyway changes its place, it does not come twice.
    private mutating func lift(_ songs: [Track], _ current: Track?) -> [Track] {
        // The same song found elsewhere has no place of the list in its name: it is known by the video.
        var seen: Set<String> = []
        let l = songs.filter { $0.id != current?.id && seen.insert($0.id).inserted }
        let v = Set(l.map(\.video))
        let ids = Set(l.map(\.id)).union(coming.filter { v.contains($0.video) }.map(\.id))
        queued.removeAll { ids.contains($0.id) }
        order = Array(order.prefix(max(0, at + 1))) + ahead.filter { !ids.contains($0.id) }
        out.formUnion(ids)
        added.formUnion(ids)
        return l
    }
    /// Queued no more. Songs of the list go back among those that are coming.
    mutating func unqueue(_ songs: [Track], shuffle: Bool) {
        let ids = Set(songs.map(\.id))
        queued.removeAll { ids.contains($0.id) }
        out.subtract(ids)
        added.subtract(ids)
        let v = Set(songs.map(\.video))
        let there = Set((order + queued).map(\.id))
        let back = list.filter { v.contains($0.video) && !there.contains($0.id) }
        guard !back.isEmpty else { return }
        out.subtract(back.map(\.id))
        if shuffle || byHand {
            for t in back {
                let from = min(order.count, max(0, at + 1))
                order.insert(t, at: Int.random(in: from...order.count))
            }
            return
        }
        let h = here
        order = laid(list, h)
        at = h.flatMap(place) ?? at
    }
    /// One line from now on, the queued songs and the rest of the list alike.
    private mutating func rest(_ l: [Track]) {
        order = Array(order.prefix(max(0, at + 1))) + l
        queued = []
        byHand = true
    }
    mutating func move(_ from: IndexSet, _ to: Int) {
        var l = coming
        guard from.allSatisfy(l.indices.contains), to <= l.count else { return }
        l.move(fromOffsets: from, toOffset: to)
        rest(l)
    }
    mutating func drop(_ ids: Set<String>) {
        guard coming.contains(where: { ids.contains($0.id) }) else { return }
        out.formUnion(ids)
        rest(coming.filter { !ids.contains($0.id) })
    }
    /// Songs drawn into it from elsewhere.
    mutating func put(_ songs: [Track], at i: Int, but current: Track?) {
        let n = min(i, coming.count)
        let before = Set(coming.prefix(n).map(\.id))
        let l = lift(songs, current)
        var all = coming
        all.insert(contentsOf: l, at: all.prefix { before.contains($0.id) }.count)
        rest(all)
    }
    /// What `putBack` needs to undo an edit.
    struct Edit {
        fileprivate let now: String?
        fileprivate let coming: [Track]
        fileprivate let queued: Set<String>, added: Set<String>
        fileprivate let byHand: Bool
    }
    func edit(_ current: Track?) -> Edit {
        Edit(now: current?.id, coming: coming, queued: Set(queued.map(\.id)), added: added, byHand: byHand)
    }
    /// An edit undone: what was coming comes again, but for what has been played since.
    mutating func putBack(_ e: Edit, after current: Track?) {
        let played = current?.id == e.now ? nil : e.coming.firstIndex { $0.id == current?.id }
        let l = played.map { Array(e.coming[($0 + 1)...]) } ?? e.coming
        out.subtract(l.map(\.id))
        out.formUnion(e.queued)
        added = e.added
        rest(l.filter { !e.queued.contains($0.id) })
        queued = l.filter { e.queued.contains($0.id) }
        byHand = e.byHand
    }

    // MARK: the list changes under it

    /// Sorted, a song added or taken out: what comes next follows it. `left`: the shuffle is on, and these have not
    /// sounded in its round.
    mutating func follow(_ songs: [Track], left: Set<String>?) {
        let old = order
        let h = here
        let gone = Set(list.map(\.id)).subtracting(songs.map(\.id))
        let new = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        list = songs
        if byHand {
            // What was taken out of the list goes, what came into it stands at the end, the rest as it was put.
            let known = Set(old.map(\.id)).union(queued.map(\.id))
            at -= old.prefix(max(0, at + 1)).filter { gone.contains($0.id) }.count
            order =
                old.filter { !gone.contains($0.id) }.map { new[$0.id] ?? $0 }
                + songs.filter { !known.contains($0.id) && !out.contains($0.id) }
        } else if let left {
            let known = Set(old.map(\.id))
            let before = old.prefix(max(0, at)).filter { new[$0.id] != nil }.count
            order = old.compactMap { new[$0.id] }
            at = h.map { new[$0.id] != nil } == true ? before : before - 1
            // A new song goes among those still left, one that has sounded (put back by an undo) among the others.
            for t in songs where !known.contains(t.id) && !out.contains(t.id) {
                let edge = order.indices.first { $0 > at && !left.contains(order[$0].id) } ?? order.count
                order.insert(t, at: Int.random(in: left.contains(t.id) ? (at + 1)...edge : edge...order.count))
            }
        } else {
            order = laid(songs, h)
            at = h.flatMap(place) ?? old.prefix(max(0, at)).filter { new[$0.id] != nil }.count - 1
        }
        // A song played twice was counted twice.
        at = max(-1, min(at, order.count - 1))
    }
    /// A song added a moment ago got its place from YouTube: the same song under its new name. `t`: as it is called
    /// now, before the change.
    mutating func rename(_ t: Track, _ entry: String) {
        var new = t
        new.entry = entry
        func put(_ l: inout [Track]) { for i in l.indices where l[i].id == t.id { l[i].entry = entry } }
        put(&order)
        put(&list)
        put(&queued)
        if added.remove(t.id) != nil { added.insert(new.id) }
        if out.remove(t.id) != nil { out.insert(new.id) }
    }

    // MARK: the next launch

    /// What of it the list alone does not tell.
    struct Kept: Codable {
        var queued: [Track] = []
        /// Put in order by hand: everything that was coming, by id, and the songs of it that are not the list's.
        var coming: [String]?
        var guests: [Track]?
        var out: Set<String>?
    }
    func kept(_ current: Track?) -> Kept {
        let mine = Set(list.map(\.id))
        // A queued song that was playing is queued again.
        var k = Kept(queued: (current.map { mine.contains($0.id) ? [] : [$0] } ?? []) + queued)
        if byHand {
            k.coming = ahead.map(\.id)
            k.guests = ahead.filter { !mine.contains($0.id) }
        }
        if !out.isEmpty { k.out = out }
        return k
    }
    /// As it was left. `dealt`: as in `begin`.
    init(_ songs: [Track], with t: Track, dealt: [Track]?, _ k: Kept) {
        list = songs
        var seen: Set<String> = [t.id]
        queued = k.queued.filter { seen.insert($0.id).inserted }
        added = Set(queued.map(\.id))
        out = (k.out ?? []).union(added)
        order = laid(dealt ?? songs, t)
        at = dealt == nil ? place(of: t) ?? 0 : 0
        guard let coming = k.coming else { return }
        let guests = k.guests ?? []
        let known = Dictionary((songs + guests).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        added.formUnion(guests.map(\.id))
        let l = coming.compactMap { known[$0] }.filter { seen.insert($0.id).inserted }
        let q = queued
        rest(l)
        queued = q
        // The rest of the list has gone by, or was taken out.
        out.formUnion(Set(songs.map(\.id)).subtracting(order.map(\.id)))
    }
    init() {}
}
