import AVFoundation
import Observation

/// What is known about songs beyond their row: release and plays. Read once, the plays again after a month, kept on the
/// disk.
@MainActor final class Facts {
    struct One: Codable {
        var released: String?
        var plays: Int?
        var at: Date
    }
    private struct Kept: Codable {
        var songs: [String: One] = [:]
        var years: [String: String] = [:]
    }  // years: of albums
    private var kept = Kept()
    private let file = AppFolder.url.appending(path: "facts.json")
    // asked for while one reading goes on
    private var busy: Task<Void, Never>?, next: (([Track]), @MainActor () -> Void)?
    init() {
        if let k = Disk.read(Kept.self, file) { kept = k }
    }

    func fill(_ l: [Track]) -> [Track] {
        l.map { t in
            if t.episode != nil { return t }  // its day and its plays came with it
            var t = t
            let f = kept.songs[t.video]
            t.released = f?.released ?? t.albumID.flatMap { kept.years[$0] }
            t.plays = f?.plays ?? t.plays
            return t
        }
    }
    /// One's own songs: the day of release and the plays. `told` after every handful, so the columns fill while one
    /// looks.
    func read(_ songs: [Track], told: @escaping @MainActor () -> Void) {
        guard busy == nil else {
            next = (songs, told)
            return
        }
        let old = Date.now - 30 * 86400
        var seen = Set<String>()
        let songs = songs.filter { $0.episode == nil }
        let want = songs.filter { seen.insert($0.video).inserted && (kept.songs[$0.video].map { $0.at < old } ?? true) }
        guard !want.isEmpty else { return }
        busy = Task {
            defer {
                busy = nil
                if let (l, t) = next {
                    next = nil
                    read(l, told: t)
                }
            }
            // Songs of one album together: one question gives the plays of them all. Four at a time was no trouble to
            // YouTube (454 songs, 2026-12-25).
            var groups = Dictionary(grouping: want) { $0.albumID ?? $0.video }.map(\.value)
            var bad = 0
            // Three rounds without an answer: no line, or YouTube has had enough of this address. The rest another time.
            while !groups.isEmpty, bad < 3 {
                let some = groups.suffix(4)
                groups.removeLast(some.count)
                var got = false
                await withTaskGroup(of: ([String: One], String?, String?, Bool).self) { g in
                    for l in some {
                        let known = kept.songs
                        g.addTask {
                            var out: [String: One] = [:]
                            var a: (year: String?, plays: [String: Int])?
                            var lost = 0
                            if let id = l[0].albumID { a = try? await YouTube.shared.album(id) }
                            for t in l {
                                var day = known[t.video]?.released
                                var whole = true
                                if day == nil {
                                    whole = false
                                    if lost < 2 {  // two refused: the rest of the album would be too
                                        do {
                                            day = try await YouTube.shared.release(t.video)
                                            whole = true
                                        } catch { lost += 1 }
                                    }
                                }  // no answer: what is known is shown, and it is asked again
                                if t.albumID != nil, a == nil { continue }  // not read: asked for another time
                                out[t.video] = One(
                                    released: day,
                                    plays: a?.plays[t.video] ?? a?.plays[t.title.lowercased()] ?? known[t.video]?.plays,
                                    at: whole ? .now : .distantPast)
                            }
                            return (out, l[0].albumID, a?.year, a != nil || lost == 0 && l[0].albumID == nil)
                        }
                    }
                    for await (o, id, year, came) in g {
                        if came { got = true }
                        kept.songs.merge(o) { $1 }
                        if let id, let year { kept.years[id] = year }
                    }
                }
                bad = got ? 0 : bad + 1
                keep()
                told()
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }
    /// Songs found or on an artist's page: the plays are in the row, the year is that of the album.
    func years(_ songs: [Track], told: @escaping @MainActor () -> Void) async {
        var ids = Array(
            Set(songs.filter { $0.episode == nil && kept.songs[$0.video]?.released == nil }.compactMap(\.albumID))
                .filter {
                    kept.years[$0] == nil
                })
        while !ids.isEmpty, !Task.isCancelled {
            let some = ids.suffix(4)
            ids.removeLast(some.count)
            await withTaskGroup(of: (String, String?).self) { g in
                for a in some { g.addTask { (a, try? await YouTube.shared.album(a).year) } }
                for await (a, y) in g { if let y { kept.years[a] = y } }
            }
            keep()
            told()
        }
    }
    private func keep() { Disk.write(kept, file) }
}

/// The songs as files in Music, Canticum: AAC as YouTube gives it, not encoded again, with title, artist, album, year
/// and cover.
@MainActor @Observable final class Shelf {
    static let shared = Shelf()
    /// `track`: the song itself, so that what lies here is a list of its own, with no playlist round it. Files of
    /// before have it put in by `know`.
    struct Saved: Codable {
        var file: String
        var gain: Float
        var kbps: Int
        var length: Double?
        var track: Track? = nil
        var size: Int? = nil
    }
    private(set) var have: [String: Saved] = [:]
    private(set) var waiting: [Track] = []
    // songs that could not be saved, by title: told once when the line is through
    private(set) var failed: [String: String] = [:]
    private(set) var stalled: String?  // why the whole line stands: no network, a full disk, the account
    @ObservationIgnored var told: ((String) -> Void)?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var suspect: Set<String> = []
    @ObservationIgnored private var said: Set<String> = []  // of the failed ones, those already told of
    @ObservationIgnored private var run = 0  // a line begun anew does not hear the failures of the one before
    @ObservationIgnored var trouble: ((Fault, Track) -> Void)?
    @ObservationIgnored private var working: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let list = AppFolder.url.appending(path: "files.json")
    private struct Kept: Codable {
        var have: [String: Saved]
        var waiting: [Track]
    }
    static let folder =
        AppFolder.test.map { $0.appending(path: "Files") } ?? URL.musicDirectory.appending(path: "Canticum")

    private init() {
        if let k = Disk.read(Kept.self, list) {
            have = k.have
            waiting = k.waiting
        }
        look()
    }
    /// A file taken away by hand is simply not here any more.
    private(set) var away = false  // the folder is not there: its songs are remembered and may be fetched again
    func look() {
        // The whole folder away (a disk not connected, a move half done) says nothing of the songs in it.
        away = !FileManager.default.fileExists(atPath: Self.folder.path)
        if away { return }
        let h = have.filter { FileManager.default.fileExists(atPath: Self.folder.appending(path: $0.value.file).path) }
        if h.count != have.count {
            have = h
            keep()
        }
    }
    private func keep() { Disk.write(Kept(have: have, waiting: waiting), list) }

    func file(_ video: String) -> (url: URL, saved: Saved)? {
        guard let s = have[video] else { return nil }
        let u = Self.folder.appending(path: s.file)
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        return (u, s)
    }
    /// A song did not play from its file. Whether the file is at fault is looked at, and only then it is made anew.
    func check(_ t: Track) async {
        guard let f = file(t.video) else { return }
        let a = AVURLAsset(url: f.url)
        // The head of a file may be sound and the rest not: a second failure is enough.
        if let d = try? await a.load(.duration).seconds, (try? await a.load(.isPlayable)) == true,
            abs(d - (f.saved.length ?? d)) < 0.5, suspect.insert(t.video).inserted
        {
            return
        }
        have[t.video] = nil
        try? FileManager.default.trashItem(at: f.url, resultingItemURL: nil)
        keep()
        want([t])
    }

    /// What a press of the button would bring: not what YouTube has just refused to give, or the button would stand
    /// there for ever.
    func missing(_ l: [Track]) -> [Track] { l.filter { (away || have[$0.video] == nil) && failed[$0.video] == nil } }
    /// A playlist as its button tells it. Songs in the line are under way, even while the line rests for half a minute.
    func state(_ l: [Track]) -> Keeping {
        let gone = missing(l)
        if gone.isEmpty {
            // Nothing more can be brought; none of it is here, though: YouTube refuses these.
            let here = l.contains { have[$0.video] != nil }
            return here || l.isEmpty ? .yes : .stopped("YouTube Music does not give these songs.")
        }
        let v = Set(waiting.map(\.video))
        // one song of it on its way is not the list on its way
        guard gone.allSatisfy({ v.contains($0.video) }) else { return .no }
        return stalled.map(Keeping.stopped) ?? .on(Double(l.count - gone.count) / Double(max(1, l.count)))
    }
    /// After a stop: the line again, and those YouTube would not give.
    func goOn(_ l: [Track]) { if missing(l).isEmpty { want(l.filter { failed[$0.video] != nil }) } else { go() } }
    /// Whether a song liked or put into a playlist is saved with no press of a button. Off at first:
    /// `canticum-cli save-songs on`.
    static var byItself: Bool {
        get { settings.bool(forKey: "saveSongs") }
        set { settings.set(newValue, forKey: "saveSongs") }
    }
    /// Songs that have just become one's own.
    func come(_ l: [Track]) { if Self.byItself { want(l) } }
    func want(_ l: [Track]) {
        for t in l { failed[t.video] = nil }
        var known = Set(waiting.map(\.video))
        waiting += l.filter { (away || have[$0.video] == nil) && known.insert($0.video).inserted }
        keep()
        go()
    }
    func cancel(_ l: [Track]) {
        let v = Set(l.map(\.video))
        waiting.removeAll { v.contains($0.video) }
        for (k, t) in working where v.contains(k) { t.cancel() }
        keep()
    }
    private static func weigh(_ file: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: folder.appending(path: file).path))?[.size] as? Int
    }

    // MARK: what lies here

    /// Every song on the disk, by its name.
    var songs: [Track] {
        away
            ? []
            : have.values.compactMap(\.track).sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }
    var weight: String {
        ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: Locale(identifier: "en_US")).format(
            Int64(have.values.compactMap(\.size).reduce(0, +)))
    }
    /// The songs saved before their names were kept with them: as the playlists and albums have them, or else as the
    /// file is called.
    func know(_ all: () -> [Track]) {
        // One read off its file's name has no cover: it is put right when a list that knows it has come.
        func bare(_ s: Saved) -> Bool { s.track?.art == nil }
        guard have.values.contains(where: { bare($0) || $0.size == nil }) else { return }
        let by = Dictionary(all().map { ($0.video, $0) }, uniquingKeysWith: { a, _ in a })
        for (v, s) in have where s.track == nil || s.size == nil || (bare(s) && by[v] != nil) {
            var t =
                (bare(s) ? by[v] : nil) ?? s.track
                ?? {
                    let n = s.file.replacing(/\.m4a$/, with: "").replacing(":", with: "/")
                    let p = n.split(separator: " - ", maxSplits: 1).map(String.init)
                    return Track(
                        video: v, title: p.last ?? n, artists: p.count == 2 ? [Artist(name: p[0])] : [],
                        seconds: Int(s.length ?? 0))
                }()
            t.entry = nil
            t.list = nil
            t.saveToken = nil
            have[v]?.track = t
            have[v]?.size = Self.weigh(s.file)
        }
        keep()
    }
    /// Into the Trash; Undo brings them back. They stay in their playlists and play from YouTube.
    func remove(_ videos: Set<String>, _ undo: UndoManager) {
        var gone: [(String, Saved, URL)] = []
        for v in videos {
            guard let f = file(v) else {
                have[v] = nil
                continue
            }
            var there: NSURL?
            do { try FileManager.default.trashItem(at: f.url, resultingItemURL: &there) } catch {
                told?(error.localizedDescription)
                continue
            }
            have[v] = nil
            if let there { gone.append((v, f.saved, there as URL)) }
        }
        keep()
        guard !gone.isEmpty else { return }
        undo.registerUndo(withTarget: self) { s in
            MainActor.assumeIsolated {
                for (v, k, u) in gone where s.have[v] == nil {
                    if (try? FileManager.default.moveItem(at: u, to: Self.folder.appending(path: k.file))) != nil {
                        s.have[v] = k
                    }
                }
                s.keep()
                let back = Set(gone.map(\.0))
                undo.registerUndo(withTarget: s) { s in MainActor.assumeIsolated { s.remove(back, undo) } }
            }
        }
        undo.setActionName(gone.count == 1 ? "Remove Download" : "Remove \(gone.count) Downloads")
    }
    private struct Spoilt: Error {}  // this one song came wrong; the way to the others is open
    /// Three at a time; what is listened to goes its own way and does not stand in this line.
    func go() {
        if stalled != nil {
            stalled = nil
            run += 1
        }
        let mine = run
        for t in waiting where working.count < 3 && working[t.video] == nil {
            working[t.video] = Task {
                var on = true
                do {
                    let s = try await fetch(t)
                    if away {
                        have[t.video] = s
                        look()
                    } else {
                        have[t.video] = s
                    }
                    drop(t)
                } catch  where Task.isCancelled {} catch let f as Fault {
                    if case .refused = f {
                        failed[t.video] = t.title
                        drop(t)
                    } else {
                        on = false
                        // No answer in time is the line's trouble, not the account's: the line goes on by itself.
                        if case .slow = f {
                            again()
                        } else if f.grave {
                            if stalled == nil, mine == run {
                                stalled = f.localizedDescription
                                trouble?(f, t)
                            }
                        } else {
                            again()
                        }
                    }
                } catch
                    where error is Spoilt
                    || ((error as NSError).domain == AVFoundationErrorDomain
                        && (error as NSError).code != AVError.diskFull.rawValue)
                {
                    failed[t.video] = t.title
                    drop(t)
                } catch {
                    on = false
                    if stalled == nil, mine == run {
                        stalled = error.localizedDescription
                        told?("The download stopped. \(error.localizedDescription)")
                    }
                }  // the disk: full, or closed to us
                working[t.video] = nil
                keep()
                if on, stalled == nil { go() }
                if waiting.isEmpty, working.isEmpty, !failed.isEmpty {
                    let new = failed.filter { !said.contains($0.key) }
                    said.formUnion(new.keys)
                    if !new.isEmpty {
                        told?("Not saved to the disk: " + new.values.sorted().joined(separator: ", ") + ".")
                    }
                }
            }
        }
    }
    /// The network or YouTube stumbled: in half a minute the line goes on by itself, so the ring stays.
    private func again() {
        guard resting == nil else { return }
        resting = Task {
            try? await Task.sleep(for: .seconds(30))
            resting = nil
            if stalled == nil { go() }
        }
    }
    private func drop(_ t: Track) { waiting.removeAll { $0.video == t.video } }
    private func fetch(_ t: Track) async throws -> Saved {
        // for looking at the button in a test machine, where there is no account
        if AppFolder.test != nil, let s = ProcessInfo.processInfo.environment["CANTICUM_SLOW"].flatMap(Double.init) {
            try await Task.sleep(for: .seconds(s))
            let n = free(t)
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try Data().write(to: Self.folder.appending(path: n))
            return Saved(file: n, gain: 1, kbps: 256, length: nil)
        }
        var t = t
        if t.released == nil { t.released = try? await YouTube.shared.release(t.video) }
        for fresh in [false, true] {
            let s = try await YouTube.shared.sound(t.video, fresh: fresh)
            var r = URLRequest(url: s.file)
            r.setValue("bytes=0-", forHTTPHeaderField: "Range")
            r.timeoutInterval = 60
            let raw = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
            let made = raw.deletingPathExtension().appendingPathExtension("m4a")
            defer { for u in [raw, made] { try? FileManager.default.removeItem(at: u) } }
            let d: Data
            let resp: URLResponse
            do { (d, resp) = try await bareNet.data(for: r) } catch let e as URLError {
                throw e.code == .cancelled ? CancellationError() : Fault.offline
            }
            guard let h = resp as? HTTPURLResponse, h.statusCode == 206,
                let whole = h.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) }
                ), whole == d.count
            else {
                if fresh { throw Spoilt() }
                continue  // the address has died: a new one
            }
            try d.write(to: raw)
            // YouTube's file tells AVFoundation twice its length; cut to the length of its own index it is right.
            guard let e = AVAssetExportSession(asset: AVURLAsset(url: raw), presetName: AVAssetExportPresetPassthrough)
            else { throw Spoilt() }
            e.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: s.length, preferredTimescale: 44100))
            e.metadata = await tags(t)
            try await e.export(to: made, as: .m4a)
            guard abs(try await AVURLAsset(url: made).load(.duration).seconds - s.length) < 0.2 else { throw Spoilt() }
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let name = free(t)
            try FileManager.default.moveItem(at: made, to: Self.folder.appending(path: name))
            var plain = t
            plain.entry = nil
            plain.list = nil
            plain.saveToken = nil
            return Saved(file: name, gain: s.gain, kbps: s.kbps, length: s.length, track: plain, size: Self.weigh(name))
        }
        throw Spoilt()
    }
    /// «AC/DC - Thunderstruck.m4a»: Finder shows a colon in a name as a slash. A name already taken gets the album,
    /// then a number.
    private func free(_ t: Track) -> String {
        let clean = { (s: String) in String(s.replacing("/", with: ":").replacing("\0", with: "").prefix(90)) }
        var base = clean(t.artists.first?.name ?? "") + " - " + clean(t.title)
        if base.hasPrefix(".") { base = "_" + base }
        let tries = [base] + (t.album.map { ["\(base) (\(clean($0)))"] } ?? []) + (2..<100).map { "\(base) \($0)" }
        let taken = Set(have.filter { $0.key != t.video }.values.map { $0.file.lowercased() })
        return
            (tries.first {
                !taken.contains("\($0).m4a".lowercased())
                    && !FileManager.default.fileExists(atPath: Self.folder.appending(path: "\($0).m4a").path)
            } ?? "\(base) \(t.video)") + ".m4a"
    }
    private func tags(_ t: Track) async -> [AVMetadataItem] {
        func item(_ i: AVMetadataIdentifier, _ v: any NSCopying & NSObjectProtocol, _ type: CFString? = nil)
            -> AVMetadataItem
        {
            let m = AVMutableMetadataItem()
            m.identifier = i
            m.value = v
            m.extendedLanguageTag = "und"
            if let type { m.dataType = type as String }
            return m
        }
        var out = [
            item(.iTunesMetadataSongName, t.title as NSString), item(.iTunesMetadataArtist, t.artist as NSString),
            item(.iTunesMetadataUserComment, "https://music.youtube.com/watch?v=\(t.video)" as NSString),
        ]
        if let a = t.album { out.append(item(.iTunesMetadataAlbum, a as NSString)) }
        if let r = t.released { out.append(item(.iTunesMetadataReleaseDate, r as NSString)) }
        if let u = t.art.flatMap({ URL(string: Pictures.address($0, 1000)) }),
            let (d, _) = try? await bareNet.data(from: u), d.starts(with: [0xFF, 0xD8])
        {
            out.append(item(.iTunesMetadataCoverArt, d as NSData, kCMMetadataBaseDataType_JPEG))
        }
        return out
    }
}
