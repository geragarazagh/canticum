# AGENTS.md: Canticum

A YouTube Music player for macOS 27 in Swift 6 and SwiftUI, with no web page in it but Google’s sign-in, and no Xcode project: `./build` compiles everything with `swiftc`. Unofficial, not affiliated with Google.

## Where things are

- `kit/src`: what Canticum shares with [Vidimus](https://github.com/geragarazagh/vidimus), the same files in both; a change goes into both. `host.swift` says what the kit asks of an app, and the compiler tells what one lacks. `nav.swift` tabs, back and forward; `windows.swift`; `shell.swift` keys, mouse, menus, the quit; `parts.swift` motion, zoom, the strip of tabs, buttons, the picture viewer; `reading.swift`, `textmenu.swift` text with links; `words.swift` pictures and files asked for without an account, a word for a moment.
- In the kit too: `google.swift`, one question to YouTube, its signature and everything that can go wrong with it (`Fault`), its JSON (`J`); `session.swift` the accounts and their sign-ins in the Keychain, `signin.swift` Google's own page in a window, `account.swift` the picture at the top right; `solver.swift` with `kit/solver` (yt-dlp's), the two puzzles that lock YouTube's whole files, `pieces.swift` such a file as a list of its pieces; `changes.swift` what is changed at YouTube, one after another; `disk.swift` files and settings; `port.swift` the way from a terminal to the open app; `updates.swift` Sparkle.
- `src/api.swift`: what is asked of YouTube Music and how the answers are read.
- `player.swift`: the sound; `queue.swift`: what comes after what, a thing by itself; `seam.swift`: where a song's own sound begins and ends, so that one follows the other without a gap. `store.swift`: songs as files in Music/Canticum, release dates and plays.
- `library.swift`: the one object the window shows, and what it comes back to at the next launch. What it does lies in files by topic: `refreshing.swift` the playlists read, `sorting.swift`, `going.swift` screens and links, `finding.swift` search, albums and artists, `editing.swift` playlists changed, `keeping.swift` likes, saved albums, artists followed, `people.swift` the accounts, `suggesting.swift` what is offered under a playlist, `more.swift` Home, lyrics, what is told to a watch history. `screens.swift`: what a tab can show.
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
- What is listened to is written down only after `canticum-cli log on`, a song liked or added is saved to the disk by itself only after `save-songs on`; both are off at first. The journal stays on the Mac. Names of songs and artists go to Apple and MusicBrainz only after `canticum-cli genres on`.
- When YouTube changes, the error names the line that did not understand it («changed at api.swift:…»); yt-dlp and ytmusicapi usually have the new form first, and the solver's two files are yt-dlp's.
- A file the app keeps is read and written by `Disk` alone. A new field of a kept type is optional, or the older file cannot be read (a default of its own does not help: Swift asks for the key all the same); one that cannot be read is put aside as NAME.damaged.json before it is written anew.
- What is changed at YouTube goes through `changes`, with what takes it off the screen again: never by a task of its own, or two quick presses may arrive the other way round.
- `swift-format` with `.swift-format` before a commit.
- `Queue` says itself what must stay true of it (`fault`); whoever changes it tries it with random presses.
