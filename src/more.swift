import Observation
import SwiftUI

/// What may stand beside the list and beside the cover: what comes next, the words of the song.
enum Side: String { case queue, lyrics }

/// The words of the song in the player.
@MainActor @Observable final class Sung {
    fileprivate(set) var video: String?
    fileprivate(set) var lyrics: Lyrics?
    fileprivate(set) var known = false  // it has been found out whether there are any
    fileprivate(set) var failed = false  // the question did not get through
    /// The line that is being sung: the last one begun.
    func line(at s: Double) -> Int? {
        guard let l = lyrics, l.timed else { return nil }
        return l.lines.lastIndex { ($0.start ?? .infinity) <= s + 0.15 }
    }  // 0.15: so that the line is lit when its first sound comes, not after
}

/// Home as it comes in, row by row.
@MainActor @Observable final class Front {
    fileprivate(set) var rows: [Row] = []
    fileprivate(set) var next: String?
    fileprivate(set) var fault: String?
    fileprivate(set) var loading = false
    @ObservationIgnored fileprivate var read = Date.distantPast
    @ObservationIgnored fileprivate var work: Task<Void, Never>?
}

extension Library {
    func front(_ p: Person) -> Front { feeds[p] ?? Front() }
    /// Read when it is looked at, and anew after half an hour or when asked.
    func front(_ p: Person, anew: Bool) { if anew || front(p).read < .now - 1800 { read(p, more: false) } }
    func more(_ p: Person) { read(p, more: true) }
    /// The next rows did not come: they are asked for once more.
    func again(_ p: Person) {
        front(p).fault = nil
        more(p)
    }
    private func read(_ p: Person, more: Bool) {
        let f = feeds[p] ?? Front()
        feed(p, f)
        if more { guard !f.loading, f.next != nil, f.fault == nil else { return } } else { f.work?.cancel() }
        f.loading = true
        f.fault = nil
        f.work = Task {
            do {
                let r = try await YouTube.shared.home(p, next: more ? f.next : nil)
                guard !Task.isCancelled else { return }
                f.rows = (more ? f.rows : []) + r.rows
                f.next = r.next
                f.loading = false
                if !more { f.read = .now }
            } catch {
                if !Task.isCancelled {
                    f.loading = false
                    f.fault = error.localizedDescription
                }
            }
        }
    }

    /// What is being told to a watch history; the app closes after it.
    static var telling: Task<Void, Never>?

    func chooseCover(_ p: Playlist) {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]
        o.prompt = "Choose"
        if o.runModal() == .OK, let u = o.url { cover(p, u) }
    }

    // MARK: the song in the player

    private static let words = AppFolder.url.appending(path: "Lyrics")
    /// Another song: its words, kept beside the songs so that they are there without the internet too, and whether it
    /// is liked.
    func turned(_ t: Track?) {
        guard let t else {
            sung.video = nil
            sung.lyrics = nil
            sung.known = false
            sung.failed = false
            return
        }
        guard sung.video != t.video else { return }
        let file = Self.words.appending(path: t.video + ".json")
        let kept = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Lyrics.self, from: $0) }
        sung.video = t.video
        sung.lyrics = kept
        sung.known = kept != nil
        sung.failed = false
        guard let p = singer else { return }
        let old = ratings[p.id + " " + t.video]
        if kept != nil, old != nil { return }
        Task {
            // Songs passed over quickly ask for nothing.
            try? await Task.sleep(for: .milliseconds(600))
            guard sung.video == t.video else { return }
            guard let a = try? await YouTube.shared.about(t.video, p) else {
                if sung.video == t.video, kept == nil { sung.failed = true }
                return
            }
            learned(t.video, a.like, p, was: old)
            guard kept == nil else { return }
            do {
                let l = if let k = a.words { try await YouTube.shared.lyrics(k) } else { nil as Lyrics? }
                if let l {
                    try? FileManager.default.createDirectory(at: Self.words, withIntermediateDirectories: true)
                    try? JSONEncoder().encode(l).write(to: file, options: .atomic)
                }
                if sung.video == t.video {
                    sung.lyrics = l
                    sung.known = true
                }
            } catch { if sung.video == t.video { sung.failed = true } }
        }
    }

    func lyricsAgain() {
        sung.video = nil
        turned(player.current)
    }

    /// An account whose watch history is on is told what has sounded, as the site tells it: its Home and its recap live
    /// by that. Where history is off
    /// nothing is told.
    func report(_ t: Track, _ from: Double, _ to: Double) {
        guard let p = singer, has[p]?.records == true else { return }
        let before = Self.telling
        Self.telling = Task {
            await before?.value
            await YouTube.shared.report(t.video, from: from, to: to, p)
        }
    }
}
