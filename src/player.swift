import AppKit
import AVFoundation
import MediaPlayer
import Network
import Observation

/// Where the playing songs came from: the list that is then followed.
enum Source: Codable, Hashable {
    case playlist(String)
    case search(String)
    case artist(String)
    case disc(String)
    case row(String)
    case files
    var isSearch: Bool { if case .search = self { true } else { false } }
}
/// What comes when a song or its list has ended.
enum Again: String, CaseIterable { case off, all, one }

/// What is told, and what can be copied into a report.
struct Trouble: Equatable {
    var title: String, text: String, report: String, signIn = false, who: Person?
    init(_ f: Fault, _ song: Track? = nil) {
        title =
            switch f {
            case .signedOut: "The music does not come through your account."
            case .changed: "YouTube Music has changed."
            default: "YouTube Music does not answer."
            }
        text = f.errorDescription ?? ""
        if case .signedOut(let p) = f {
            signIn = true
            who = p
        }
        report =
            "Canticum \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"), \(Date.now.formatted(.iso8601))\n\(text)\n\(f.mark)"
            + (song.map { "\n\($0.title), \($0.artist), \($0.video)" } ?? "")
    }
}

/// The place in the song, apart from everything else, so that a tick redraws the scrubber alone.
@MainActor @Observable final class Place {
    var seconds = 0.0
    var length = 0.0
    // the part of the song under the pointer while the line is dragged: every line and label follows it
    var held: Double?
    var part: Double { held ?? (length > 0 ? min(1, seconds / length) : 0) }
    var shown: Double { held.map { $0 * length } ?? seconds }
    /// The seconds to be read: never past the length the list gives, where the stream is a little longer.
    func told(_ t: Track?) -> Int {
        let s = Int(shown)
        return t.map { $0.seconds > 0 ? min(s, $0.seconds) : s } ?? s
    }
}

/// One song with its sound, made ready before its turn: that is what makes Next immediate.
@MainActor final class Deck {
    let track: Track
    private(set) var player: AVPlayer?
    private(set) var until = Date.distantFuture  // when its address dies
    var wanted = false  // to sound as soon as it can
    var start = 0.0  // where to begin, after a repeat attempt
    var failed: ((Error) -> Void)?
    var stirred: (() -> Void)?  // it began to sound, or stopped to wait for more
    private(set) var sounds = false
    private(set) var filed = false  // it plays from the disk
    private var job: Task<Void, Never>?
    private var watch: NSKeyValueObservation?, pulse: NSKeyValueObservation?
    private var hand: Hand?
    private(set) var kbps = 0
    private var gain: Float = 1  // to YouTube's even loudness
    var loud: Float { didSet { player?.volume = (lean ?? gain) * loud } }

    init(_ t: Track, fresh: Bool = false, loud l: Float = 1) {
        track = t
        loud = l
        job = Task { [weak self] in
            do {
                let item: AVPlayerItem
                let gain: Float
                if !fresh, let f = Shelf.shared.file(t.video) {
                    item = AVPlayerItem(url: f.url)
                    gain = f.saved.gain
                    guard let self else { return }
                    kbps = f.saved.kbps
                    filed = true
                } else {
                    let s = try await YouTube.shared.sound(t.video, fresh: fresh)
                    guard let self, !Task.isCancelled else { return }
                    let asset = AVURLAsset(url: s.url)
                    if let l = s.list {
                        hand = Hand(l)
                        asset.resourceLoader.setDelegate(hand, queue: .main)
                    }
                    kbps = s.kbps
                    until = s.until
                    gain = s.gain
                    sound = s
                    item = AVPlayerItem(asset: asset)
                    item.preferredForwardBufferDuration = 15
                }
                guard let self, !Task.isCancelled else { return }
                let p = AVPlayer(playerItem: item)
                self.gain = gain
                p.volume = gain * loud
                p.allowsExternalPlayback = false
                player = p
                pulse = p.observe(\.timeControlStatus) { [weak self] p, _ in
                    let on = p.timeControlStatus == .playing
                    Task { @MainActor in
                        if let self, self.sounds != on {
                            self.sounds = on
                            self.stirred?()
                        }
                    }
                }
                watch = item.observe(\.status) { [weak self] i, _ in
                    let st = i.status
                    let e = i.error
                    Task { @MainActor in
                        guard let self else { return }
                        if st == .failed { self.failed?(e ?? Fault.offline) }
                        if st == .readyToPlay { self.ready() }
                    }
                }
            } catch is CancellationError {} catch { self?.failed?(error) }
        }
    }
    private func ready() {
        guard let player else { return }
        if start > 0 {
            player.seek(
                to: .init(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            start = 0
        }
        if wanted {
            player.play()
        } else {
            player.automaticallyWaitsToMinimizeStalling = false
            player.preroll(atRate: 1)
        }
    }
    func play() {
        wanted = true
        guard let player, player.currentItem?.status == .readyToPlay else { return }
        // Chosen by hand it is as loud as it should be; one gone on with after a pause keeps coming round.
        if player.currentTime().seconds < 0.1, lean != nil {
            ease?.cancel()
            lean = nil
            player.volume = gain * loud
        }
        player.playImmediately(atRate: 1)
        player.automaticallyWaitsToMinimizeStalling = true
    }
    func pause() {
        wanted = false
        player?.pause()
    }

    // The seam: this song begins at the very moment the one before it ends, by the clock of the sound itself (0.05 ms
    // off, measured, from the disk and from the
    // stream alike). Begun by the news that the other has ended it came a tenth of a second late.

    private(set) var ends: Ends?
    private var measured: Task<Void, Never>?, misses = 0, sound: YouTube.Sound?
    func measure() {
        guard ends == nil, measured == nil, misses < 3, player?.currentItem?.status == .readyToPlay else { return }
        measured = Task { [weak self, track, filed, sound] in
            let e: Ends? =
                if filed {
                    if let u = Shelf.shared.file(track.video)?.url {
                        await Task.detached { Seam.ends(u) }.value
                    } else {
                        nil
                    }
                } else if let sound { await Seam.ends(sound) } else { nil }
            guard let self else { return }
            if let e {
                ends = e
            } else if ends == nil {
                misses += 1
                try? await Task.sleep(for: .seconds(2))
            }
            measured = nil  // the line may be back in a moment
        }
    }
    /// Known already from another player of the same song.
    func take(_ e: Ends?) { if ends == nil { ends = e } }
    /// Each song is evened out by itself, and between two songs of one album that run into one another the music would
    /// leap: the second begins as loud as the
    /// first and comes to its own loudness over ten seconds, which is not heard.
    func lean(on d: Deck) {
        lean = d.lean ?? d.gain
        player?.volume = (lean ?? gain) * loud
    }
    private var lean: Float?, ease: Task<Void, Never>?
    private func comeRound() {
        ease?.cancel()
        guard let from = lean, from > 0, gain > 0, abs(from - gain) > 0.001 else {
            lean = nil
            player?.volume = gain * loud
            return
        }
        ease = Task { [weak self] in
            for n in 1...100 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self else { return }
                lean = n == 100 ? nil : from * pow(gain / from, Float(n) / 100)
                player?.volume = (lean ?? gain) * loud
            }
        }
    }
    /// It does sound, as it was set to.
    var runs: Bool { player.map { $0.rate == 1 && $0.currentItem?.status == .readyToPlay && $0.error == nil } ?? false }
    /// Set to begin when `d` comes to its last sound; the moment by the Mac's clock, or nil: it cannot be done in time.
    func follow(_ d: Deck) async -> Double? {
        guard let p = player, p.currentItem?.status == .readyToPlay, let head = ends?.head, let tail = d.ends?.tail
        else { return nil }
        let to = CMTime(seconds: head, preferredTimescale: 44100)
        p.automaticallyWaitsToMinimizeStalling = false
        guard await p.seek(to: to, toleranceBefore: .zero, toleranceAfter: .zero), !Task.isCancelled, p.rate == 0,
            await p.preroll(atRate: 1), !Task.isCancelled, p.rate == 0, let clock = d.player?.currentItem?.timebase,
            CMTimebaseGetRate(clock) == 1
        else { return nil }
        let at = CMSyncConvertTime(
            CMTime(seconds: tail, preferredTimescale: 44100), from: clock, to: CMClockGetHostTimeClock())
        guard at.isNumeric, at.seconds > Self.now + 0.03 else { return nil }
        p.automaticallyWaitsToMinimizeStalling = false
        p.setRate(1, time: to, atHostTime: at)
        return at.seconds
    }
    static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    /// It has begun by itself and goes on as any other.
    func goOn() {
        wanted = true
        player?.automaticallyWaitsToMinimizeStalling = true
        comeRound()
    }
    func unfollow() {
        wanted = false
        ease?.cancel()
        lean = nil
        player?.volume = gain * loud
        player?.cancelPendingPrerolls()
        player?.pause()
        player?.seek(to: .zero)
    }
    func drop() {
        job?.cancel()
        measured?.cancel()
        ease?.cancel()
        watch = nil
        pulse = nil
        failed = nil
        stirred = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

/// Hands the player the list of pieces we wrote ourselves, as if it were a file; the pieces it fetches from YouTube
/// itself.
final class Hand: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    private let list: Data
    init(_ l: String) { list = Data(l.utf8) }
    func resourceLoader(
        _: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest
    ) -> Bool {
        r.contentInformationRequest?.contentType = "public.m3u-playlist"
        r.contentInformationRequest?.contentLength = Int64(list.count)
        r.contentInformationRequest?.isByteRangeAccessSupported = false
        r.dataRequest?.respond(with: list)
        r.finishLoading()
        return true
    }
}

/// Shuffle as a deck of cards: until every song of a list has sounded, none of them comes again, over closed apps and
/// days as well.
/// What is kept is not an order but which songs have sounded, so the list may change and any song may be chosen by hand
/// in between:
/// the shuffle goes on with the songs still left. A song counts from its first sound, wherever it was played from,
/// skipped or not.
struct Rounds: Codable, Sendable {
    // song (its video) -> its number among everything that ever sounded; a count, not a date: the clock may be set back
    private(set) var heard: [String: Int] = [:]
    private(set) var began: [String: Int] = [:]  // list -> the number its present round began after
    private(set) var count = 0

    /// The songs of the list this round still owes. A list without a name (a search) keeps no round.
    func left(_ songs: [Track], _ list: String?) -> [Track] {
        let b = list.map { began[$0] ?? 0 } ?? count
        return songs.filter { heard[$0.video] ?? 0 <= b }
    }
    /// The whole list in the order it will go: `first`, then the songs still left, then, as the next round, the ones
    /// that have sounded.
    /// In each part the half of the list that rested longest goes before the other half, so that the last songs of one
    /// round
    /// do not open the next: between two times of one song there is always half the list.
    mutating func order(_ songs: [Track], _ list: String?, first: Track? = nil, without refused: Set<String> = [])
        -> [Track]
    {
        turn(songs, list, refused)
        let left = Set(left(songs, list).map(\.id))
        let all = songs.shuffled()
        let rested = Set(
            all.sorted { heard[$0.video] ?? 0 < heard[$1.video] ?? 0 }.prefix((all.count + 1) / 2).map(\.id))
        func part(_ l: Bool, _ r: Bool) -> [Track] {
            all.filter { $0.id != first?.id && left.contains($0.id) == l && rested.contains($0.id) == r }
        }
        return (first.map { [$0] } ?? []) + part(true, true) + part(true, false) + part(false, true)
            + part(false, false)
    }
    mutating func sounded(_ t: Track, in songs: [Track], _ list: String?, without refused: Set<String>) {
        count += 1
        heard[t.video] = count
        turn(songs, list, refused)
    }
    /// All have sounded, but for those YouTube refuses: a new round.
    private mutating func turn(_ songs: [Track], _ list: String?, _ refused: Set<String>) {
        if let list, !songs.isEmpty, left(songs, list).allSatisfy({ refused.contains($0.video) }) {
            began[list] = count
        }
    }
    mutating func forget(_ list: String) { began[list] = nil }
}

@MainActor @Observable final class Player {
    private(set) var current: Track?
    private(set) var playing = false
    private(set) var source: Source?
    @ObservationIgnored var whose: (() -> Person?)?
    private(set) var owner: Person?  // in whose name everything was done when this list was begun
    private(set) var shuffle = false
    private(set) var again = Again.off
    /// The player's own loudness, beside the Mac's; kept.
    private(set) var volume = UserDefaults.standard.object(forKey: "volume") as? Float ?? 1
    var muted = false { didSet { level() } }
    func loud(_ v: Float) {
        stay()
        volume = min(1, max(0, v))
        UserDefaults.standard.set(volume, forKey: "volume")
        muted = false
    }
    private func level() {
        for d in Array(decks.values) + [twin].compactMap(\.self) { d.loud = muted ? 0 : volume * fading }
    }
    private(set) var fault: String?
    var trouble: Trouble?  // the account's way is broken: said on the screen
    // songs YouTube does not give, with its reason: passed over, shown pale
    private(set) var refused: [String: String] = [:]
    private(set) var loading = false  // to sound, and not yet sounding
    @ObservationIgnored var changed: (() -> Void)?  // something to remember for the next launch
    @ObservationIgnored var wake: (() -> Void)?  // the play key while nothing is chosen
    // songs refused one after another while made ready: three, and it is not about the songs
    @ObservationIgnored private var dead = 0
    // the network went, and the music with it: it goes on by itself if the network is back within three minutes, not
    // hours later
    @ObservationIgnored private var cutOff: Date?
    @ObservationIgnored private let line = NWPathMonitor()
    @ObservationIgnored private var began = Date.distantPast
    @ObservationIgnored private var way = 0  // how we came to the song: 1 onwards, -1 back, 0 it was chosen
    @ObservationIgnored private var misses = 0
    let place = Place()
    let journal = Journal()

    private var at = 0
    private var order: [Track] = []  // the songs in the order they go, and where we are in it
    // «Repeat All»: the list once more, as it will go; made before the last song ends
    @ObservationIgnored private var round2: [Track]?
    // the queue was put in order by hand: a sort of the list does not undo that
    @ObservationIgnored private var byHand = false
    @ObservationIgnored var turned: ((Track?) -> Void)?  // another song is in the player
    @ObservationIgnored var heard: ((Track, Double, Double) -> Void)?  // a stretch of it has sounded, from and to
    /// What of the song has truly sounded and is not told yet; a leap ends a stretch.
    @ObservationIgnored private var stretch = (from: 0.0, sum: 0.0, told: false, kept: [(Double, Double)]())
    @ObservationIgnored private var list: [Track] = []  // the same songs as the window shows them
    @ObservationIgnored private var aside = false { didSet { if !aside { found = nil } } }
    // the search the song beside the order came from; none: it came by «Play Next»
    @ObservationIgnored private var found: Source?
    @ObservationIgnored var rounds = Rounds()
    @ObservationIgnored private var counted = false  // the present song is already among those that sounded
    private var round: String? {
        switch source {
        case .playlist(let id), .artist(let id), .disc(let id): id
        case .files: "files"
        default: nil
        }
    }
    private var pale: Set<String> { Set(refused.keys) }
    /// How many songs of the playing list this round still owes.
    var left: Int { rounds.left(list, round).count }
    // «Play Next»: taken before the order goes on; `aside`: such a one is playing
    private(set) var queued: [Track] = []
    @ObservationIgnored private var decks: [String: Deck] = [:]
    @ObservationIgnored private var tick: (AVPlayer, Any)?
    @ObservationIgnored private var retried: String?
    @ObservationIgnored private var from = 0.0  // where the present attempt began
    @ObservationIgnored private var ended: NSObjectProtocol?
    @ObservationIgnored private var cut: NSObjectProtocol?

    init() {
        ended = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] n in
            let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated {
                if let self, item === self.deck?.player?.currentItem { self.next(byItself: true, ended: true) }
            }
        }
        cut = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] n in
            let item = n.object as? AVPlayerItem
            let e = n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated {
                if let self, let t = self.current, let d = self.deck, item === d.player?.currentItem {
                    self.broke(d, t, e ?? Fault.offline)
                }
            }
        }
        remote()
        line.pathUpdateHandler = { [weak self] p in
            let on = p.status == .satisfied
            Task { @MainActor in
                guard on, let self else { return }
                if let c = self.cutOff {
                    self.cutOff = nil
                    if c > .now - 180 { self.toggle() }
                }
                if Shelf.shared.stalled == nil { Shelf.shared.go() }
            }
        }
        line.start(queue: .main)
    }
    /// The sound itself, for checks: the clock of the player runs.
    var sounding: Double { deck?.player?.currentTime().seconds ?? -1 }
    var kbps: Int { deck?.kbps ?? 0 }
    /// For the next launch: the song and its place; while a found song or a «Play Next» one from elsewhere plays, the
    /// song of the list it stands beside.
    var mark: (Track, Double)? {
        guard let c = current else { return nil }
        let mine = Set(list.map(\.id))
        if found == nil, mine.contains(c.id) { return (c, place.seconds) }
        return (order.prefix(at + 1).last { mine.contains($0.id) } ?? order.first { mine.contains($0.id) }).map {
            ($0, 0)
        }
    }
    private var deck: Deck? { current.flatMap { decks[$0.id] } }

    // MARK: from song to song without a gap

    @ObservationIgnored private var twin: Deck?  // the same song once more, for Repeat One: it cannot follow itself
    // set to begin by the clock, and begun once `at` has come
    @ObservationIgnored private var armed: (id: String, deck: Deck, at: Double)?
    @ObservationIgnored private var arming: Task<Void, Never>?
    /// What comes when this song has come to its end by itself: as `next` has it.
    private func following() -> Track? {
        guard let current, sleep != .song else { return nil }
        if again == .one { return current }
        if let q = queued.first { return q }
        if let n = order.indices.first(where: { $0 > at && refused[order[$0].video] == nil }) { return order[n] }
        return again == .all && counted ? anew()?.first { refused[$0.video] == nil } : nil
    }
    /// Asked five times a second. The ends of both songs are looked at in its last 25 seconds, for a stream they are
    /// fetched; the last seconds of this one set the other.
    private func seam(_ now: Double) {
        guard playing, armed == nil, arming == nil, fading == 1, place.length > 0, place.length - now < 25,
            let d = deck, let t = following()
        else { return }
        let n: Deck
        if t.id == current?.id {
            if let x = twin, x.track.id != t.id || x.until <= .now {
                x.drop()
                twin = nil
            }
            if twin == nil { twin = Deck(t, loud: muted ? 0 : volume) }
            n = twin!
            n.take(d.ends)
        } else {
            guard let x = decks[t.id] else { return }
            n = x
        }
        d.measure()
        n.measure()
        guard let end = d.ends?.tail, n.ends != nil, n.until > .now, case let left = end - now, left < 2.5, left > 0.4
        else { return }
        if !shuffle, t.id != current?.id, let a = d.track.albumID, a == n.track.albumID { n.lean(on: d) }
        arming = Task { [weak self] in
            let at = await n.follow(d)
            guard let self else { return }
            guard !Task.isCancelled else {
                if deck !== n { n.unfollow() }
                return
            }  // `disarm` has let go of it meanwhile, and it may have been chosen by hand
            arming = nil
            if let at, deck === d, playing { armed = (t.id, n, at) } else { n.unfollow() }
        }
    }
    /// Paused, moved, or another song is to come after all.
    private func disarm() {
        arming?.cancel()
        arming = nil
        armed?.deck.unfollow()
        armed = nil
    }

    // MARK: what the window asks

    /// A found song plays alone. If a playlist or an artist's songs were on, they go on after it from their place, in
    /// the same order.
    func play(_ t: Track, from songs: [Track], _ from: Source, began why: String = "chosen") {
        var songs = songs
        closeStretch(at: place.seconds)
        tellHeard()  // while it is still known whose list it was
        if from.isSearch {
            if current != nil, let source, !source.isSearch {
                aside = true
                found = from
                way = 0
                dead = 0
                queued.removeAll { $0.id == t.id }
                begin(t, why: ("another", why))
                return
            }
            songs = [t]
        }
        source = from
        owner = whose?()
        list = songs
        round2 = nil
        aside = false
        way = 0
        dead = 0
        begun(anew: t)
        if shuffle {
            order = laid(rounds.order(songs, round, first: t, without: pale), t)
            at = 0
        } else {
            order = laid(songs, t)
            at = order.firstIndex { $0.id == t.id } ?? 0
        }
        begin(t, why: ("another", why))
    }
    func play(all songs: [Track], _ from: Source, shuffled: Bool) {
        shuffle = shuffled
        source = from
        let shuffled = shuffled && !from.isSearch  // of what was found the first is the likeliest one
        let l = shuffled ? rounds.order(songs, round, without: pale) : songs
        if let t = shuffled ? l.first(where: { refused[$0.video] == nil }) ?? l.first : l.first {
            play(t, from: songs, from, began: "list")
        }
    }
    func toggle() {
        cutOff = nil
        dead = 0
        if fault != nil || deck == nil, let current {
            begin(current, at: place.seconds < place.length - 1 ? place.seconds : 0)
            return
        }  // stood at its very end: from the start
        guard let deck else { return }
        playing.toggle()
        if playing, let current {
            deck.play()
            if let h = held, journal.now == nil {
                journal.begin(current, at: place.seconds, found ?? source, shuffle: shuffle, why: h)
            } else {
                journal.resumed(current, at: place.seconds, found ?? source, shuffle: shuffle)
            }
            held = nil
        } else {
            disarm()
            deck.pause()
            journal.paused(at: place.seconds)
        }
        stir()
        tell()
        changed?()
    }
    /// The cover of a row: pause under a second click, but not under the second half of the double click that began the
    /// song.
    func press() { if began < .now - NSEvent.doubleClickInterval { toggle() } }
    /// `ended`: the song has come to its end; a refused one is passed over by itself too.
    func next(byItself: Bool = false, ended: Bool = false) {
        guard current != nil else { return }
        way = 1
        let out = byItself ? "end" : "next"
        if ended, sleep == .song {
            sleep = nil
            hush = true
        }
        defer { hush = false }
        if byItself, again == .one, let current {
            counted = false
            begin(current, why: (out, "repeat"))
            return
        }
        if !queued.isEmpty {
            aside = true
            found = nil
            begin(queued.removeFirst(), why: (out, "queued"))
            return
        }
        guard let n = order.indices.first(where: { $0 > at && refused[order[$0].video] == nil }) else {
            // Once more from the start, each round of the shuffle in an order of its own.
            if again == .all, let l = anew(), let t = l.first(where: { refused[$0.video] == nil }) {
                order = l
                at = l.firstIndex { $0.id == t.id } ?? 0
                round2 = nil
                byHand = false
                self.out = []
                added = []
                aside = false
                counted = false
                begin(t, why: (out, "repeat"))
                return
            }
            // The end of the list, unless songs are left and YouTube gives none of them.
            if byItself { journal.end("end", at: place.length) }
            if byItself, let left = order.indices.first(where: { $0 > at }) {
                fault = refused[order[left].video]
                deck?.pause()
                playing = false
                stir()
                tell()
            } else if byItself || fault != nil {
                stop()
            }
            return
        }
        aside = false
        at = n
        begin(order[at], why: (out, byItself ? "itself" : "next"))
    }
    /// A few seconds in, Previous starts the song again; at its very start it goes one back (Apple Music does the
    /// same).
    func previous() {
        guard current != nil else { return }
        if place.seconds > 3 {
            afresh()
            return
        }
        if aside, order.indices.contains(at) {
            aside = false
            begin(order[at], why: ("previous", "previous"))
            return
        }
        if !back() { afresh() }
    }
    private func afresh() {
        journal.act("again", at: place.seconds)
        seek(0, told: true)
        tellHeard()
        stretch = (0, 0, false, [])
    }
    private func anew() -> [Track]? {
        if round2 == nil, !list.isEmpty {
            var l = shuffle ? rounds.order(list, round, without: pale) : list
            // The song that has just been passed over unheard is still owed, but not at once.
            if shuffle, l.count > 2, l[0].id == current?.id { l.insert(l.removeFirst(), at: l.count / 2) }
            round2 = l
        }
        return round2
    }
    /// The playing song may be gone from the list: then the place is already that of the one before it.
    private func back() -> Bool {
        let here = order.indices.contains(at) && order[at].id != current?.id ? at + 1 : at
        guard let n = order.indices.last(where: { $0 < here && refused[order[$0].video] == nil }) else { return false }
        way = -1
        aside = false
        at = n
        begin(order[at], why: ("previous", "previous"))
        return true
    }
    func playNext(_ songs: [Track]) {
        guard current != nil else { return }
        let l = lift(songs)
        queued.insert(contentsOf: l, at: 0)
        prepare()
    }
    /// A song that was coming anyway changes its place, it does not come twice.
    private func lift(_ songs: [Track]) -> [Track] {
        // The same song found elsewhere has no place of the list in its name: it is known by the video.
        let l = songs.filter { $0.id != current?.id }
        let v = Set(l.map(\.video))
        let ids = Set(l.map(\.id)).union(ahead.filter { v.contains($0.video) }.map(\.id))
        queued.removeAll { ids.contains($0.id) }
        order = Array(order.prefix(max(0, at + 1))) + ahead.filter { !ids.contains($0.id) }
        out.formUnion(ids)
        added.formUnion(ids)
        return l
    }
    /// The list without what was taken out of it by hand or stands in the queue.
    private func laid(_ l: [Track], _ but: Track?) -> [Track] { l.filter { !out.contains($0.id) || $0.id == but?.id } }
    /// The order is about to be made anew: what was queued by hand and has not sounded stays queued, wherever it was
    /// drawn to.
    private func begun(anew t: Track?) {
        if byHand {
            let had = Set(queued.map(\.id))
            queued += ahead.filter { added.contains($0.id) && !had.contains($0.id) }
        }
        queued.removeAll { $0.id == t?.id }
        byHand = false
        out = Set(queued.map(\.id))
        added = out
    }
    /// After what was queued before it, ahead of the rest of the list.
    func queue(_ songs: [Track]) {
        guard current != nil else { return }
        let l = lift(songs)
        // Once put in order by hand it is all one line: after the last of what was queued, there too.
        if byHand {
            let i = order.indices.last { $0 > at && added.contains(order[$0].id) } ?? at
            order.insert(contentsOf: l, at: min(order.count, max(0, i + 1)))
        } else {
            queued += l
        }
        prepare()
    }
    func unqueue(_ songs: [Track]) {
        let ids = Set(songs.map(\.id))
        queued.removeAll { ids.contains($0.id) }
        out.subtract(ids)
        added.subtract(ids)
        settle(songs)
        prepare()
    }
    /// Songs of the list that are queued no more go back among those that are coming.
    private func settle(_ songs: [Track]) {
        let v = Set(songs.map(\.video))
        let back = list.filter { v.contains($0.video) && !order.contains($0) }
        guard !back.isEmpty else { return }
        out.subtract(back.map(\.id))
        if shuffle || byHand {
            for t in back {
                let from = min(order.count, max(0, at + 1))
                order.insert(t, at: Int.random(in: from...order.count))
            }
            return
        }
        let here = order.indices.contains(at) ? order[at] : nil
        order = laid(list, here)
        at = here.flatMap { h in order.firstIndex { $0.id == h.id } } ?? at
    }
    @ObservationIgnored private var added: Set<String> = []  // queued by hand

    // MARK: the sleep timer

    enum Sleep: Equatable {
        case song
        case at(Date, minutes: Int)
        /// The words are those of Apple's Podcasts. 0: off, -1: this song.
        static let all = [
            (0, "Off"), (15, "15 Minutes"), (30, "30 Minutes"), (45, "45 Minutes"), (60, "1 Hour"), (120, "2 Hours"),
            (-1, "When Current Song Ends"),
        ]
        init?(minutes n: Int) {
            if n == 0 { return nil }
            self = n < 0 ? .song : .at(.now + Double(n) * 60, minutes: n)
        }
        var minutes: Int { if case .at(_, let n) = self { n } else { -1 } }
        var name: String {
            if case .at(let d, _) = self {
                "Stops at \(d.formatted(date: .omitted, time: .shortened))"
            } else {
                "Stops When Current Song Ends"
            }
        }
    }
    private(set) var sleep: Sleep?
    @ObservationIgnored private var sleeping: Task<Void, Never>?
    @ObservationIgnored private var fading: Float = 1 { didSet { level() } }
    @ObservationIgnored private var held: String?  // how that song came to be, told to the journal when it sounds
    @ObservationIgnored private var hush = false  // the song that comes next is made ready and waits
    func fallAsleep(_ s: Sleep?) {
        sleeping?.cancel()
        sleep = s
        fading = 1
        if s == .song { disarm() }
        guard case .at(let when, _) = s else { return }
        sleeping = Task {
            try? await Task.sleep(for: .seconds(max(0, when.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            // Ten seconds down to silence: a sound cut off wakes one up.
            if playing {
                for n in 1...100 {
                    fading = pow(1 - Float(n) / 100, 2)
                    try? await Task.sleep(for: .milliseconds(100))
                    if Task.isCancelled { return }
                    if !playing { break }
                }
            }
            // A line that comes back must not bring the music back with it.
            sleep = nil
            cutOff = nil
            if playing {
                playing = false
                disarm()
                deck?.pause()
                journal.paused(at: place.seconds, "sleep")
                stir()
                tell()
                changed?()
            }
            fading = 1
        }
    }
    /// Awake after all: the volume or the song is touched while the sound goes down.
    private func stay() { if fading < 1 { fallAsleep(nil) } }

    // MARK: the queue as it is seen

    /// Everything that comes after the present song.
    var coming: [Track] { queued + ahead }
    private var ahead: ArraySlice<Track> { order.isEmpty ? [] : order[min(order.count, max(0, at + 1))...] }
    /// Put in order by hand it is one line, the queued songs and the rest of the list alike.
    private func rest(_ l: [Track]) {
        order = Array(order.prefix(max(0, at + 1))) + l
        queued = []
        byHand = true
        prepare()
    }
    func moveQueue(_ from: IndexSet, _ to: Int) {
        var l = coming
        guard from.allSatisfy(l.indices.contains), to <= l.count else { return }
        l.move(fromOffsets: from, toOffset: to)
        rest(l)
    }
    func dropQueue(_ ids: Set<String>) {
        out.formUnion(ids)
        rest(coming.filter { !ids.contains($0.id) })
    }
    // taken out of the queue by hand, though the list still has them
    @ObservationIgnored private var out: Set<String> = []
    /// A song of the queue at once: those before it are passed over.
    func jump(_ t: Track) {
        guard let i = coming.firstIndex(where: { $0.id == t.id }) else { return }
        way = 0
        dead = 0
        found = nil
        if i < queued.count {
            queued.removeFirst(i + 1)
            aside = true
        } else {
            at += 1 + i - queued.count
            queued = []
            aside = false
        }
        begin(t, why: ("another", "queue"))
    }
    /// An edit of the queue undone: what was coming comes again, but for what has been played since.
    func putBack(_ l: [Track]) {
        guard let current else { return }
        let l = l.firstIndex { $0.id == current.id }.map { Array(l[($0 + 1)...]) } ?? l
        out.subtract(l.map(\.id))
        rest(l)
    }
    /// Songs drawn into the queue from elsewhere.
    func put(_ songs: [Track], at i: Int) {
        guard current != nil else { return }
        let ids = Set(songs.map(\.id))
        var l = coming
        var at = min(i, l.count)
        at -= l.prefix(at).filter { ids.contains($0.id) }.count
        l.removeAll { ids.contains($0.id) }
        l.insert(contentsOf: songs.filter { $0.id != current?.id }, at: at)
        added.formUnion(ids)
        rest(l)
    }
    func setAgain(_ a: Again) {
        again = a
        round2 = nil
        prepare()
        changed?()
    }
    func seek(_ s: Double, told: Bool = false) {
        guard s.isFinite, current != nil else { return }
        disarm()
        let s = min(max(0, s), max(0, place.length))
        journal.sought(from: place.seconds, to: s, told: told)
        closeStretch(at: place.seconds)
        stretch.from = s
        place.seconds = s
        from = min(from, s)
        changed?()
        guard let d = deck, d.player?.currentItem?.status == .readyToPlay else {
            deck?.start = s
            return
        }  // still loading: it will begin there
        d.player?.seek(to: .init(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        tell()
    }
    func start(_ on: Bool, _ a: Again) {
        shuffle = on
        again = a
    }  // as it was at the last launch
    /// The song of the last launch, at its place, silent until asked.
    /// What was queued by hand, for the next launch: only what still stands apart from the list.
    var kept: [Track] {
        (current.map { c in list.contains { $0.id == c.id } ? [] : [c] } ?? []) + queued
            + (byHand ? ahead.filter { added.contains($0.id) } : [])
    }
    var laidOut: [Track] { list }
    func restore(_ t: Track, _ songs: [Track], _ from: Source, at s: Double, queue q: [Track] = []) {
        // Nothing is asked of YouTube before something is pressed.
        queued = q.filter { $0.id != t.id }
        added = Set(queued.map(\.id))
        out = added
        stretch.from = s
        source = from
        list = songs
        current = t
        place.length = Double(t.seconds)
        place.seconds = min(s, place.length)
        order = shuffle ? rounds.order(songs, round, first: t) : songs
        at = shuffle ? 0 : songs.firstIndex { $0.id == t.id } ?? 0
        turned?(t)
    }
    func setShuffle(_ on: Bool) {
        shuffle = on
        round2 = nil
        defer { changed?() }
        guard current != nil else { return }
        let here = order.indices.contains(at) ? order[at] : nil
        begun(anew: nil)
        if on {
            order = laid(rounds.order(list, round, first: here, without: pale), here)
            at = here == nil ? -1 : 0
        } else {
            order = laid(list, here)
            at = here.flatMap { h in order.firstIndex { $0.id == h.id } } ?? -1
        }
        prepare()
    }
    /// The list changed on the screen (sorted, a song added or taken out): what comes next follows it, the song goes
    /// on.
    func follow(_ songs: [Track], _ from: Source) {
        guard source == from, songs != list else { return }
        let old = order
        let here = old.indices.contains(at) ? old[at] : nil
        let gone = Set(list.map(\.id)).subtracting(songs.map(\.id))
        list = songs
        round2 = nil
        if byHand {
            // What was taken out of the list goes, what came into it stands at the end, the rest as it was put.
            let new = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let known = Set(old.map(\.id)).union(queued.map(\.id))
            at -= old.prefix(max(0, at + 1)).filter { gone.contains($0.id) }.count
            order =
                old.filter { !gone.contains($0.id) }.map { new[$0.id] ?? $0 }
                + songs.filter { !known.contains($0.id) && !out.contains($0.id) }
        } else if shuffle {
            let new = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let known = Set(old.map(\.id))
            let before = old.prefix(max(0, at)).filter { new[$0.id] != nil }.count
            order = old.compactMap { new[$0.id] }
            at = here.map { new[$0.id] != nil } == true ? before : before - 1
            // A new song goes among those still left, one that has sounded (put back by an undo) among the others.
            let left = Set(rounds.left(songs, round).map(\.id))
            for t in songs where !known.contains(t.id) && !out.contains(t.id) {
                let edge = order.indices.first { $0 > at && !left.contains(order[$0].id) } ?? order.count
                order.insert(t, at: Int.random(in: left.contains(t.id) ? (at + 1)...edge : edge...order.count))
            }
        } else {
            order = laid(songs, here)
            if let here, let i = order.firstIndex(where: { $0.id == here.id }) {
                at = i
            } else {
                let left = Set(songs.map(\.id))
                at = old.prefix(max(0, at)).filter { left.contains($0.id) }.count - 1
            }
        }
        prepare()
    }
    /// A song added a moment ago got its place id from YouTube: the same song under its new name.
    func rename(_ old: String, _ new: String) {
        if current?.id == old { current?.entry = new }
        if let a = armed, a.id == old { armed?.id = new } else if arming != nil { disarm() }
        for i in order.indices where order[i].id == old { order[i].entry = new }
        for i in list.indices where list[i].id == old { list[i].entry = new }
        for i in queued.indices where queued[i].id == old { queued[i].entry = new }
        if let d = decks.removeValue(forKey: old) {
            var t = d.track
            t.entry = new
            decks[t.id] = d
        }
    }
    /// The app closes: what has sounded is told.
    func leave() {
        closeStretch(at: place.seconds)
        tellHeard()
    }
    func stop() {
        journal.end("stop", at: place.seconds)
        if sleep == .song { fallAsleep(nil) }
        closeStretch(at: place.seconds)
        tellHeard()
        stretch = (0, 0, false, [])
        disarm()
        twin?.drop()
        twin = nil
        untick()
        decks.values.forEach { $0.drop() }
        decks = [:]
        turned?(nil)
        current = nil
        playing = false
        loading = false
        cutOff = nil
        round2 = nil
        source = nil
        order = []
        list = []
        queued = []
        at = 0
        aside = false
        fault = nil
        place.seconds = 0
        place.length = 0
        place.held = nil
        tell()
        changed?()
    }

    // MARK: the sound

    /// `why`: how the song before ended and this one began; none: the same song goes on.
    /// `silent`: the song is made ready and waits, because pause was pressed meanwhile.
    private func begin(
        _ t: Track, fresh: Bool = false, at start: Double = 0, silent: Bool = false,
        why: (ended: String, began: String)? = nil
    ) {
        if let why {
            journal.end(why.ended, at: why.ended == "end" ? place.length : place.seconds)
            closeStretch(at: place.seconds)
            tellHeard()
            stretch = (start, 0, false, [])
        }
        // Set beforehand, it sounds already: nothing of it is touched.
        let begun = armed.flatMap { a in
            a.id == t.id && why?.ended == "end" && start == 0 && !silent && !hush && Deck.now > a.at - 0.01
                && a.deck.runs ? a.deck : nil
        }
        if begun == nil { disarm() }
        armed = nil
        let hushed = hush
        let silent = silent || hush
        hush = false
        if let why, why.ended != "end" { stay() }  // the next song by itself wakes nobody up
        deck?.pause()
        untick()
        if !fresh { retried = nil }
        fault = nil
        playing = !silent
        cutOff = nil
        if fresh { decks.removeValue(forKey: t.id)?.drop() }
        let same = current?.id == t.id
        if let begun, decks[t.id] !== begun {
            decks[t.id]?.drop()
            decks[t.id] = begun
            twin = nil
        }
        if !same {
            place.held = nil
            began = .now
            counted = false
        }
        current = t
        from = start
        place.seconds = start
        place.length = Double(t.seconds)
        held = hushed ? why?.began : nil
        if let why, !hushed {
            journal.begin(t, at: start, found ?? source, shuffle: shuffle, why: why.began)
        } else if !silent, why == nil, !fresh || journal.now == nil {
            journal.resumed(t, at: start, found ?? source, shuffle: shuffle)
        }
        let d = begun ?? make(t, fresh: fresh)
        d.start = start
        d.failed = { [weak self, weak d] e in if let d { self?.broke(d, t, e) } }
        d.stirred = { [weak self] in self?.stir() }
        if begun == nil, same || start > 0, d.player?.currentItem?.status == .readyToPlay {
            d.start = 0
            d.player?.seek(
                to: .init(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if begun != nil { d.goOn() } else if !silent { d.play() }
        stir()
        watch(d)
        prepare()
        tell()
        changed?()
        if !same { turned?(t) }
    }
    private func closeStretch(at s: Double) {
        if s - stretch.from > 1, counted || stretch.told {
            stretch.kept.append((stretch.from, s))
            stretch.sum += s - stretch.from
        }
        stretch.from = s
    }
    /// Half a minute of it counts as listened to; less is told to nobody.
    private func tellHeard() {
        if let c = current, stretch.told || stretch.sum >= 30 {
            for (a, b) in stretch.kept { heard?(c, a, b) }
            if !stretch.kept.isEmpty { stretch.told = true }
            stretch.kept = []
        }
    }
    private func stir() {
        // It waits for the line in its last seconds: the next song must not begin over it.
        if let a = armed, playing, deck?.sounds == false, Deck.now < a.at - 0.02 { disarm() }
        let l = playing && deck?.sounds != true
        if l != loading { loading = l }
    }
    private func make(_ t: Track, fresh: Bool = false) -> Deck {
        if let d = decks[t.id], d.until > .now { return d }
        decks[t.id]?.drop()
        let d = Deck(t, fresh: fresh, loud: muted ? 0 : volume * fading)
        decks[t.id] = d
        return d
    }
    /// The neighbours are kept ready, everything further is let go.
    private func prepare() {
        guard let current else { return }
        var near: [Track] = Array(queued.prefix(1))
        let fine = { (i: Int) in self.refused[self.order[i].video] == nil }
        near += order.indices.filter { $0 > at && fine($0) }.prefix(2).map { order[$0] }
        if let b = order.indices.last(where: { $0 < at && fine($0) }) { near.append(order[b]) }
        if aside, order.indices.contains(at) { near.append(order[at]) }
        // At the last song of a repeated list the first of the next round is made ready.
        if again == .all, counted, queued.isEmpty, !order.indices.contains(where: { $0 > at && fine($0) }),
            let n = anew()?.first(where: { refused[$0.video] == nil })
        {
            near.append(n)
        }
        let keep = Set(near.map(\.id) + [current.id])
        for (id, d) in decks where !keep.contains(id) {
            d.drop()
            decks[id] = nil
        }
        let after = following()?.id
        if let a = armed, a.id != after { disarm() } else if arming != nil { disarm() }
        if after != current.id || twin?.track.id != after {
            twin?.drop()
            twin = nil
        }
        guard dead < 3 else { return }
        for t in near where t.id != current.id {
            if let a = armed, a.id == t.id { continue }  // it waits for its moment
            let d = make(t)
            d.pause()
            d.stirred = nil
            if (d.player?.currentTime().seconds ?? 0) > 0.1 { d.player?.seek(to: .zero) }
            d.failed = { [weak self, weak d] e in  // tried again, and said, when its turn comes
                guard let self, let d else { return }
                for (id, x) in decks where x === d { decks[id] = nil }
                if case Fault.refused(let why) = e {
                    refused[t.video] = why
                    dead += 1
                    if dead < 3 { prepare() }
                }  // the one after it is made ready instead
            }
        }
    }
    /// One silent second attempt with a new address, then the fact is shown and the music waits: not a run through the
    /// whole list.
    private func broke(_ d: Deck, _ t: Track, _ e: Error) {
        // What AVFoundation says of a cut line is its own error: the network itself is asked.
        let lost: Set<URLError.Code> = [
            .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
            .dnsLookupFailed,
        ]
        let far = [e as NSError, (e as NSError).userInfo[NSUnderlyingErrorKey] as? NSError].contains {
            $0?.domain == NSURLErrorDomain && lost.contains(URLError.Code(rawValue: $0?.code ?? 0))
        }
        let e: Error = !(e is Fault) && !d.filed && (far || line.currentPath.status != .satisfied) ? Fault.offline : e
        guard deck === d, let t = current else { return }
        disarm()  // the song may have got its real place id meanwhile
        if d.filed { Task { await Shelf.shared.check(t) } }  // meanwhile it plays from YouTube
        if retried != t.id {
            retried = t.id
            begin(t, fresh: true, at: place.seconds, silent: !playing)
            return
        }
        decks.removeValue(forKey: t.id)?.drop()
        untick()
        let why = (e as? Fault)?.errorDescription ?? "This song does not play."
        // A song YouTube refuses is passed over when the list came to it by itself; three in a row are no longer about
        // the songs.
        if case Fault.refused = e {
            refused[t.video] = why
            misses += 1
            journal.end("refused", at: place.seconds)
            if way != 0, misses < 3, playing {
                if way > 0 {
                    next(byItself: true)
                    return
                } else if back() {
                    return
                }
            }
        }
        // No line: on to the next song that lies on the disk. With none there it waits for the line, as before.
        if case Fault.offline = e, way > 0, playing, place.seconds < 1, queued.isEmpty,
            let i = order.indices.first(where: { $0 > at && Shelf.shared.file(order[$0].video) != nil })
        {
            aside = false
            at = i
            begin(order[i], why: ("offline", "itself"))
            return
        }
        if case Fault.offline = e { cutOff = playing ? .now : nil }
        fault = why
        playing = false
        stir()
        tell()
        journal.act("fault", at: place.seconds, note: why, byHand: false)
        journal.paused(at: place.seconds)
        if let f = e as? Fault, f.grave { trouble = Trouble(f, t) }
    }
    private func watch(_ d: Deck) {
        guard let p = d.player else {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(20))
                if let self, self.deck === d { self.watch(d) }
            }
            return
        }
        untick()
        let o = p.addPeriodicTimeObserver(forInterval: .init(value: 1, timescale: 5), queue: .main) {
            [weak self, weak p] t in
            MainActor.assumeIsolated {
                guard let self, let p, self.tick?.0 === p, p.currentItem?.status == .readyToPlay else { return }
                self.place.seconds = t.seconds
                self.seam(t.seconds)
                if self.playing {
                    self.journal.tick(t.seconds, self.place.length, kbps: self.kbps, disk: self.deck?.filed ?? false)
                }
                if t.seconds > 0.5 { self.dead = 0 }
                if !self.stretch.told, self.stretch.sum + t.seconds - self.stretch.from >= 30 {
                    self.closeStretch(at: t.seconds)
                    self.tellHeard()
                }
                if t.seconds > 0.5, self.playing, !self.counted, let c = self.current {
                    self.counted = true
                    self.rounds.sounded(c, in: self.list, self.round, without: self.pale)
                    self.changed?()
                    if self.again == .all { self.prepare() }
                }
                // it played well since: the next break has its own second attempt
                if t.seconds > self.from + 10 { self.retried = nil }
                if t.seconds > 0.5, self.misses > 0 || self.refused[self.current?.video ?? ""] != nil {
                    self.misses = 0
                    self.refused[self.current?.video ?? ""] = nil
                }
                if let l = p.currentItem?.duration.seconds, l.isFinite, l > 0, abs(l - self.place.length) > 0.01 {
                    self.place.length = l
                    if self.current?.seconds == 0 { self.current?.seconds = Int(l.rounded()) }
                    self.tell()
                }
            }
        }
        tick = (p, o)
    }
    private func untick() {
        if let (p, o) = tick { p.removeTimeObserver(o) }
        tick = nil
    }

    // MARK: the play key, headphones, Control Center

    private func remote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                Journal.by("media keys") {
                    if let self, !self.playing { self.current == nil ? self.wake?() : self.toggle() }
                }
            }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { Journal.by("media keys") { if let self, self.playing { self.toggle() } } }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                Journal.by("media keys") { if let self { self.current == nil ? self.wake?() : self.toggle() } }
            }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { Journal.by("media keys") { self?.next() } }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { Journal.by("media keys") { self?.previous() } }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            let s = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            MainActor.assumeIsolated { Journal.by("media keys") { self?.seek(s) } }
            return .success
        }
    }
    private func tell() {
        let c = MPNowPlayingInfoCenter.default()
        guard let t = current else {
            c.nowPlayingInfo = nil
            c.playbackState = .stopped
            return
        }
        var i: [String: Any] = [
            MPMediaItemPropertyTitle: t.title, MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyPlaybackDuration: place.length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: place.seconds,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let img = Pictures.shared.ready(t.art, 544) {
            i[MPMediaItemPropertyArtwork] = artwork(img)
        } else {
            Task { if await Pictures.shared.load(t.art, 544) != nil, self.current?.id == t.id { self.tell() } }
        }
        c.nowPlayingInfo = i
        c.playbackState = playing ? .playing : .paused
    }
}
/// Made outside the main actor: the system asks for the picture on a queue of its own.
nonisolated private func artwork(_ img: NSImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: img.size) { _ in img }
}
