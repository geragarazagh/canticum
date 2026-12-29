---
name: canticum
description: "Drives Canticum, a YouTube Music player for Mac, via canticum-cli: plays playlists, albums and songs, steers the queue, makes and changes playlists, downloads songs, and tells what was listened to and how much. Use when the user asks to play music, change a YouTube Music playlist or get listening statistics on a Mac that has Canticum."
license: MIT
compatibility: "Apple silicon Mac with Canticum installed (/Applications/Canticum.app)."
---

# Canticum

`canticum-cli --help` lists every command: read it before one that is not below.

## Locate the CLI

Use the first that exits 0:

```sh
canticum-cli --version
/Applications/Canticum.app/Contents/MacOS/Canticum --version
```

If neither works, tell the user Canticum is not installed and stop. All commands but `stats`, `journal`, `--help` and `--version` need the app open: `open -g -a Canticum`.

## Play

```sh
canticum-cli playlists            # id, number of songs, title, whose
canticum-cli play PLAYLIST [N]    # by title or id, from its first song or the Nth
canticum-cli toggle | next | previous | shuffle on|off | volume 0-100
canticum-cli status               # what plays, as JSON
```

## Find and add

```sh
canticum-cli search WORDS         # YouTube Music
canticum-cli songs                # what is on the screen: number, id, title, artist, released, plays, time
canticum-cli play-song NUMBER     # one of them
canticum-cli discs                # the albums found; album NUMBER opens one, then songs and play-song
canticum-cli add NUMBER PLAYLIST
canticum-cli show PLAYLIST        # opens it; then:
canticum-cli suggestions          # songs YouTube Music offers under it, and playlists like it; suggestions play N | add N | other
canticum-cli undo                 # the last change of a playlist or a like; not a playlist made or deleted
```

A search takes a second, and what the library has comes first: read `status` until `coming` is false, then `songs`.

## What was listened to

```sh
canticum-cli log                  # on or off: what is played, searched and changed is written down on this Mac only after `log on`; ask the user first
canticum-cli stats month          # or today, week, year, 2026-12…; --json, --top N
canticum-cli genres on            # genres in the statistics: names of songs and artists are then looked up at Apple and MusicBrainz; ask the user first
```

## Songs on the disk

`canticum-cli download PLAYLIST` or `download all`; `save-songs on` has every song liked or put into a playlist saved by itself from then on.

## Limits

- `delete PLAYLIST` deletes it at YouTube Music, and nothing brings it back: only on the user's plain word.
- What changes the account is done only when the user asked for it.
