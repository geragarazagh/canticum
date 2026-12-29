import SwiftUI

/// nowhere: there is no playlist. `library`: words looked for in what the account has saved, not in all of YouTube
/// Music.
enum Screen: Codable, Hashable {
    case nowhere
    case playlist(String)
    case search(String)
    case artist(Artist)
    case library(String)
    case disc(Disc)
    case home(Person)
    case albums(Person)
    case artists(Person)
    case podcasts(Person)
    case downloads
}
/// Where the search field looks: everywhere, in the account's library, in what is shown.
enum Reach: Hashable { case all, library, here }
enum Whole: Hashable {
    case playlist(String)
    case song
}  // what is open on the whole screen

/// A column's heading sorts by it: up, down, and nothing else.
enum Column: String, Codable, CaseIterable { case title, artist, playlist, released, plays, time }
struct Sort: Codable, Hashable {
    var by: Column
    var up: Bool
}

/// A tab keeps nothing of its own here: the music is one for all of them.
@MainActor final class Own {
    struct Kept {}
    var kept: Kept? {
        get { nil }
        set { _ = newValue }
    }
}
/// What an account has besides its playlists. Kept on the disk, so that its pages are there at once.
// records: YouTube's watch history is on
struct Has: Codable, Equatable {
    var albums: [Disc] = [], stars: [Star] = [], records = false
    private var shows: [Disc]?  // a file of before 2026-12-29 has none
    var casts: [Disc] {
        get { shows ?? [] }
        set { shows = newValue }
    }
    init() {}
}
