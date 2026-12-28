# AGENTS.md: Canticum

A YouTube Music player for macOS 27 in Swift 6 and SwiftUI, with no web page in it and no Xcode project: `./build` compiles everything with `swiftc`. Unofficial, not affiliated with Google.

## Where things are

- `kit/`: what Canticum shares with [Vidimus](https://github.com/geragarazagh/vidimus), the same files in both; a change goes into both. `nav.swift` tabs, back and forward; `windows.swift`; `shell.swift` keys, mouse, menus; `parts.swift` motion, zoom, the strip of tabs, buttons, the picture viewer; `reading.swift` text with links; `accounts.swift` the accounts and Google's sign-in; `solver.swift` with `kit/solver` (yt-dlp's) the two puzzles that lock the sound; `updates.swift` Sparkle.
- `src/api.swift`: every request to YouTube Music. `player.swift`: the queue, the shuffle, the sound. `store.swift`: songs as files in Music/Canticum, release dates and plays. `library.swift`: playlists, search, accounts, every change with its undo. `more.swift`: Home, lyrics, what is told to a watch history.
- `views.swift`, `sidebar.swift`, `pages.swift`, `artist.swift`, `full.swift`, `mini.swift`: the window, the whole screen, the small player. `journal.swift`, `stats.swift`, `genres.swift`: what was listened to. `control.swift`: `canticum-cli`.

## Build

- `./build` needs Xcode 27 and signs ad hoc; an ad hoc copy has a new signature every time, so macOS asks for the Keychain again after each build. `SIGN_ID` names a Developer ID.
- `CHECK=FILE.swift ./build` puts in a file with `enum Stub { static func answer(_ end: String, _ body: [String: Any]) -> J? }` that answers in place of an account; `CANTICUM_HOME=FOLDER` gives the app a folder of its own, where the sign-ins lie as files and the real ones are not touched.

## What must stay true

- The sound goes through the account, the best it gives; a lost sign-in stops the music and says so, and never goes on in a guest's quality.
- The shuffle deals a list out like a deck of cards: nothing comes twice until everything has sounded, over a quit too. What is kept is which songs have sounded, not an order.
- A song taken out of every playlist keeps its file: a list read wrong must not delete music.
- A change YouTube does not take stops no other; after the last one the screen goes back to what YouTube has, and each lost one is named.
- A Table's cells do not get SwiftUI's environment: the library is one shared object.
- The cookies of an account live in the Keychain, and no page is ever opened with them.
- The journal of what was listened to stays on the Mac. Names of songs and artists go to Apple and MusicBrainz only after `canticum-cli genres on`.
- When YouTube changes, the error names the line that did not understand it («changed at api.swift:…»); yt-dlp and ytmusicapi usually have the new form first, and the solver's two files are yt-dlp's.
