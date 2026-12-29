import SwiftUI

extension Library {
    // MARK: sorting

    func songs(_ id: String) -> [Track] { sorted(playlist(id)?.tracks ?? [], sorts[id]) }
    func songs(_ a: Artist) -> [Track] {
        sorted(sheet(a).page?.songs ?? [], sorts["artist"] ?? Sort(by: .plays, up: false))
    }
    func songs(found s: Screen) -> [Track] { sorted(find(s).songs, sorts["search"]) }
    func songs(_ d: Disc) -> [Track] { sorted(sleeve(d).page?.songs ?? [], sorts[d.id]) }
    /// What lies on the disk: it plays without the internet.
    var files: [Track] { sorted(facts.fill(Shelf.shared.songs), sorts["downloads"] ?? Sort(by: .artist, up: true)) }
    func sleeve(_ d: Disc) -> Sleeve { sleeves[d] ?? Sleeve() }
    /// What of it the window shows: all, or what the words in the field leave.
    func sifted(_ l: [Track]) -> [Track] {
        sift.isEmpty
            ? l
            : l.filter { t in
                sift.allSatisfy {
                    t.title.localizedStandardContains($0) || t.artist.localizedStandardContains($0)
                        || (t.album ?? "").localizedStandardContains($0)
                }
            }
    }
    func sifted(_ words: String) -> Bool { sift.allSatisfy { words.localizedStandardContains($0) } }
    private func sorted(_ l: [Track], _ s: Sort?) -> [Track] {
        guard let s else { return l }
        func words(_ f: (Track) -> String) -> [Track] {
            l.map { ($0, f($0)) }.enumerated().sorted { a, b in
                // what is not known stands last both ways
                if a.element.1.isEmpty != b.element.1.isEmpty { return b.element.1.isEmpty }
                let c = a.element.1.localizedStandardCompare(b.element.1)
                return c == .orderedSame ? a.offset < b.offset : (c == .orderedAscending) == s.up
            }.map(\.element.0)
        }
        func numbers(_ f: (Track) -> Int?) -> [Track] {
            l.map { ($0, f($0)) }.enumerated().sorted { a, b in
                guard let x = a.element.1, let y = b.element.1 else {
                    return a.element.1 == nil && b.element.1 == nil ? a.offset < b.offset : a.element.1 != nil
                }
                return x == y ? a.offset < b.offset : (x < y) == s.up
            }.map(\.element.0)
        }
        switch s.by {
        case .title: return words(\.title)
        case .artist: return words(\.artist)
        case .playlist: return words { homes($0).first?.title ?? "" }
        case .released: return words { $0.released ?? "" }
        case .plays: return numbers(\.plays)
        case .time: return numbers { $0.seconds }
        }
    }
    func sort(_ key: String, _ s: Sort?) {
        sorts[key] = s
        remember()
        if key == "artist" {
            if case .artist(let a) = screen { player.follow(songs(a), .artist(a.id ?? a.name)) }
        } else if case .disc(let d) = screen, d.id == key {
            player.follow(songs(d), .disc(key))
        } else if key == "downloads" {
            player.follow(files, .files)
        } else if key != "search" {
            player.follow(songs(key), .playlist(key))
        }
    }
    func followAll() {
        if case .playlist(let id)? = player.source, playlist(id) != nil { player.follow(songs(id), .playlist(id)) }
    }

    var source: Source? { source(screen) }
    func source(_ s: Screen) -> Source? {
        switch s {
        case .playlist(let id): .playlist(id)
        case .search(let q), .library(let q): .search(q)
        case .artist(let a): .artist(a.id ?? a.name)
        case .disc(let d): .disc(d.id)
        case .downloads: .files
        default: nil
        }
    }
    /// What is shown is still coming in.
    var coming: Bool {
        switch screen {
        case .search, .library: find(screen).searching
        case .artist(let a): !sheet(a).opened
        case .disc(let d): !sleeve(d).opened
        default: false
        }
    }
    var shown: [Track] {
        switch screen {
        case .playlist(let id): sifted(songs(id))
        case .search, .library: sorted(find(screen).songs, sorts["search"])
        case .artist(let a): sheet(a).tab == .songs ? songs(a) : []
        case .disc(let d): sifted(songs(d))
        case .downloads: sifted(files)
        default: []
        }
    }
}
