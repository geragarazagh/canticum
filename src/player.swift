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
    case offered(String)  // under the playlist of that id
    /// A podcast, or YouTube's own lists of episodes.
    var isCast: Bool { if case .disc(let id) = self { Disc(id: id, title: "").isCast } else { false } }
    /// One song tried out: it plays beside the list that is on, and that goes on after it.
    var isAlone: Bool {
        switch self {
        case .search, .offered: true
        default: false
        }
    }
}
/// What comes when a song or its list has ended.
enum Again: String, CaseIterable { case off, all, one }

/// What is told, and what can be copied into a report.
struct Trouble: Equatable {
    var title: String, text: String, report: String, signIn = false, who: Person?
    var aged = false  // only a newer version is a cure
    init(_ f: Fault, _ song: Track? = nil) {
        title =
            switch f {
            case .signedOut(nil) where Person.all.isEmpty: "Songs play through a Google account."
            case .signedOut: "The music does not come through your account."
            case .changed: "YouTube Music has changed."
            default: "YouTube Music does not answer."
            }
        text = f.errorDescription ?? ""
        if case .changed = f { aged = true }
        if case .signedOut(let p) = f {
            if Person.all.isEmpty { text = "Search works without one." }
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
    /// How fast it goes: 1, but for an episode of a podcast.
    var pace: Float = 1 {
        didSet {
            player?.defaultRate = pace
            if wanted, pace != oldValue, player?.timeControlStatus != .paused { player?.rate = pace }
        }
    }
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
                p.defaultRate = pace
                item.audioTimePitchAlgorithm = .timeDomain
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
        player.playImmediately(atRate: pace)
        player.automaticallyWaitsToMinimizeStalling = true
    }
    func pause() {
        wanted = false
        player?.pause()
    }

    // The seam: this song begins at the very moment the one before it ends, by the clock of the sound itself (0.05 ms
    // off, measured, from the disk and from the stream alike). Begun by the news that the other has ended it came a
    // tenth of a second late.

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
    /// leap: the second begins as loud as the first and comes to its own loudness over ten seconds, which is not heard.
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
    /// that have sounded. In each part the half of the list that rested longest goes before the other half, so that the
    /// last songs of one round do not open the next: between two times of one song there is always half the list.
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
    /// Episodes go in their order, whatever was chosen for the music.
    var deals: Bool { shuffle && source?.isCast != true }
    private(set) var again = Again.off
    /// The speed of episodes; songs go as they were recorded.
    private(set) var pace = settings.object(forKey: "pace") as? Float ?? 1
    static let paces: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    static func name(_ v: Float) -> String { v.formatted(.number.locale(Locale(identifier: "en_US"))) + "×" }
    func setPace(_ v: Float) {
        pace = v
        settings.set(v, forKey: "pace")
        for d in decks.values where d.track.episode != nil { d.pace = v }
        tell()
    }
    /// Where an episode was left, while the app is open, and before that where YouTube says: only for an account whose
    /// history is on, as in Vidimus; else it begins anew.
    @ObservationIgnored var remembers: (() -> Bool)?
    @ObservationIgnored private var stood: [String: Double] = [:]
    private func resumes(_ t: Track) -> Double {
        guard let e = t.episode, remembers?() == true else { return 0 }
        let long = Double(t.seconds)
        let at = stood[t.video] ?? (e.part ?? 0) * long
        return at > 30 && at < long * 0.95 ? at : 0
    }
    /// The player's own loudness, beside the Mac's; kept.
    private(set) var volume = settings.object(forKey: "volume") as? Float ?? 1
    var muted = false { didSet { level() } }
    func loud(_ v: Float) {
        stay()
        volume = min(1, max(0, v))
        settings.set(volume, forKey: "volume")
        muted = false
    }
    private func level() {
        for d in Array(decks.values) + [twin].compactMap(\.self) { d.loud = muted ? 0 : volume * fading }
    }
    private(set) var fault: String?
    var trouble: Trouble?  // the account's way is broken: said on the screen
    // songs YouTube does not give, with its reason: passed over, shown pale
    private(set) var refused: [String: String] = [:]
    /// Refresh, or another sign-in: it may give them now.
    func forgive() {
        refused = [:]
        dead = 0
    }
    private(set) var loading = false  // to sound, and not yet sounding
    @ObservationIgnored var changed: (() -> Void)?  // something to remember for the next launch, at once
    @ObservationIgnored var moved: (() -> Void)?  // the same, but it comes thirty times a second under a held key
    @ObservationIgnored var wake: (() -> Void)?  // the play key while nothing is chosen
    // songs refused one after another while made ready: three, and it is not about the songs
    @ObservationIgnored private var dead = 0
    // the network went, and the music with it: it goes on by itself if the network is back within three minutes, not
    // hours later
    @ObservationIgnored private var cutOff: Date? {
        didSet {
            waits?.cancel()
            waits = nil
        }
    }
    @ObservationIgnored private var lostAt: Date?
    @ObservationIgnored private var waits: Task<Void, Never>?
    @ObservationIgnored private let net = NWPathMonitor()
    @ObservationIgnored private var began = Date.distantPast
    @ObservationIgnored private var way = 0  // how we came to the song: 1 onwards, -1 back, 0 it was chosen
    @ObservationIgnored private var misses = 0
    let place = Place()
    let journal = Journal()

    /// What comes after what. A song beside its order is playing: `aside`.
    private(set) var line = Queue()
    // «Repeat All»: the list once more, as it will go; made before the last song ends
    @ObservationIgnored private var round2: [Track]?
    @ObservationIgnored var turned: ((Track?) -> Void)?  // another song is in the player
    @ObservationIgnored var heard: ((Track, Double, Double) -> Void)?  // a stretch of it has sounded, from and to
    /// What of the song has truly sounded and is not told yet; a leap ends a stretch.
    @ObservationIgnored private var stretch = (from: 0.0, sum: 0.0, told: false, kept: [(Double, Double)]())
    @ObservationIgnored private var aside = false { didSet { if !aside { found = nil } } }
    // the search the song beside the order came from; none: it came by «Play Next»
    @ObservationIgnored private var found: Source?
    @ObservationIgnored var rounds = Rounds()
    @ObservationIgnored private var counted = false  // the present song is already among those that sounded
    private var round: String? { Self.round(source) }
    private static func round(_ s: Source?) -> String? {
        switch s {
        case .playlist(let id), .artist(let id), .disc(let id): id
        case .files: "files"
        default: nil
        }
    }
    private var pale: Set<String> { Set(refused.keys) }
    /// YouTube gives it.
    private func fine(_ t: Track) -> Bool { refused[t.video] == nil }
    /// How many songs of the playing list this round still owes.
    var left: Int { rounds.left(line.list, round).count }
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
        net.pathUpdateHandler = { [weak self] p in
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
        net.start(queue: .main)
    }
    /// The sound itself, for checks: the clock of the player runs.
    var sounding: Double { deck?.player?.currentTime().seconds ?? -1 }
    var kbps: Int { deck?.kbps ?? 0 }
    /// For the next launch: the song and its place; while a found song or a «Play Next» one from elsewhere plays, the
    /// song of the list it stands beside.
    var mark: (Track, Double)? {
        guard let c = current else { return nil }
        let mine = Set(line.list.map(\.id))
        if found == nil, mine.contains(c.id) { return (c, place.seconds) }
        let beside =
            line.order.prefix(line.at + 1).last { mine.contains($0.id) } ?? line.order.first { mine.contains($0.id) }
        return beside.map { ($0, 0) }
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
        if let q = line.queued.first { return q }
        if let n = line.next(where: fine) { return line.order[n] }
        return again == .all && counted ? anew()?.first(where: fine) : nil
    }
    /// Asked five times a second. The ends of both songs are looked at in its last 25 seconds, for a stream they are
    /// fetched; the last seconds of this one set the other.
    private func seam(_ now: Double) {
        guard playing, current?.episode == nil, armed == nil, arming == nil, fading == 1, place.length > 0,
            place.length - now < 25,
            let d = deck, let t = following(), t.episode == nil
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
        if from.isAlone {
            if current != nil, let source, !source.isAlone {
                aside = true
                found = from
                way = 0
                dead = 0
                line.beside(t)
                begin(t, why: ("another", why))
                return
            }
            songs = [t]
        }
        source = from
        owner = whose?()
        round2 = nil
        aside = false
        way = 0
        dead = 0
        line.begin(songs, with: t, dealt: deals ? rounds.order(songs, round, first: t, without: pale) : nil)
        begin(t, why: ("another", why))
    }
    func play(all songs: [Track], _ from: Source, shuffled: Bool) {
        // of what was found the first is the likeliest one
        // Episodes go in their order, and what was chosen for the music stays.
        let shuffled = shuffled && !from.isCast
        let l = shuffled && !from.isAlone ? rounds.order(songs, Self.round(from), without: pale) : songs
        guard let t = (shuffled ? l.first(where: fine) : nil) ?? l.first else { return }
        if !from.isCast { shuffle = shuffled }
        play(t, from: songs, from, began: "list")
        way = 1  // nobody chose this very song: if it cannot be had, the list goes on
        misses = 0
    }
    func toggle() {
        cutOff = nil
        lostAt = nil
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
                journal.begin(current, at: place.seconds, found ?? source, shuffle: deals, why: h)
            } else {
                journal.resumed(current, at: place.seconds, found ?? source, shuffle: deals)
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
        if let q = line.pop() {
            aside = true
            found = nil
            begin(q, why: (out, "queued"))
            return
        }
        guard let n = line.next(where: fine) else {
            // Once more from the start, each round of the shuffle in an order of its own.
            if again == .all, let l = anew(), let t = l.first(where: fine) {
                line.beginAgain(l, with: t)
                round2 = nil
                aside = false
                counted = false
                begin(t, why: (out, "repeat"))
                return
            }
            // The end of the list, unless songs are left and YouTube gives none of them.
            if byItself { journal.end("end", at: place.length) }
            if byItself, let left = line.ahead.first {
                fault = refused[left.video]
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
        line.go(to: n)
        begin(line.order[n], why: (out, byItself ? "itself" : "next"))
    }
    /// A few seconds in, Previous starts the song again; at its very start it goes one back (Apple Music does the
    /// same).
    func previous() {
        guard current != nil else { return }
        if place.seconds > 3 {
            afresh()
            return
        }
        if aside, let t = line.here {
            aside = false
            begin(t, why: ("previous", "previous"))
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
        if round2 == nil, !line.list.isEmpty {
            var l = deals ? rounds.order(line.list, round, without: pale) : line.list
            // The song that has just been passed over unheard is still owed, but not at once.
            if deals, l.count > 2, l[0].id == current?.id { l.insert(l.removeFirst(), at: l.count / 2) }
            round2 = l
        }
        return round2
    }
    /// The playing song may be gone from the list: then the place is already that of the one before it.
    private func back() -> Bool {
        let here = line.here.map { $0.id != current?.id } == true ? line.at + 1 : line.at
        guard let n = line.last(before: here, where: fine) else { return false }
        way = -1
        aside = false
        line.go(to: n)
        begin(line.order[n], why: ("previous", "previous"))
        return true
    }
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

    var coming: [Track] { line.coming }
    var queued: [Track] { line.queued }
    /// The neighbours of the song may be others now.
    private func edit(_ f: () -> Void) {
        guard current != nil else { return }
        f()
        prepare()
        moved?()
    }
    func playNext(_ songs: [Track]) { edit { line.playNext(songs, after: current) } }
    func queue(_ songs: [Track]) { edit { line.add(songs, after: current) } }
    func unqueue(_ songs: [Track]) { edit { line.unqueue(songs, shuffle: deals) } }
    func moveQueue(_ from: IndexSet, _ to: Int) { edit { line.move(from, to) } }
    func dropQueue(_ ids: Set<String>) { edit { line.drop(ids) } }
    /// Songs drawn into the queue from elsewhere.
    func put(_ songs: [Track], at i: Int) { edit { line.put(songs, at: i, but: current) } }
    func putBack(_ e: Queue.Edit) { edit { line.putBack(e, after: current) } }
    /// A song of the queue at once: those before it are passed over.
    func jump(_ t: Track) {
        guard let queued = line.jump(to: t) else { return }
        way = 0
        dead = 0
        found = nil
        aside = queued
        begin(t, why: ("another", "queue"))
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
        moved?()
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
    var laidOut: [Track] { line.list }
    /// The song of the last launch, at its place, silent until asked: nothing is asked of YouTube before something is
    /// pressed.
    func restore(_ t: Track, _ songs: [Track], _ from: Source, at s: Double, _ k: Queue.Kept) {
        source = from
        line = Queue(songs, with: t, dealt: deals ? rounds.order(songs, round, first: t) : nil, k)
        current = t
        stretch.from = s
        place.length = Double(t.seconds)
        place.seconds = min(s, place.length)
        turned?(t)
    }
    func setShuffle(_ on: Bool) {
        shuffle = on
        round2 = nil
        defer { changed?() }
        guard current != nil, source?.isCast != true else { return }
        line.reorder(
            dealt: deals ? rounds.order(line.list, round, first: line.here, without: pale) : nil, with: current)
        prepare()
    }
    /// The list changed on the screen (sorted, a song added or taken out): what comes next follows it, the song goes
    /// on.
    func follow(_ songs: [Track], _ from: Source) {
        guard source == from, songs != line.list else { return }
        round2 = nil
        line.follow(songs, left: deals ? Set(rounds.left(songs, round).map(\.id)) : nil)
        prepare()
    }
    /// A song added a moment ago got its place id from YouTube: the same song under its new name.
    func rename(_ t: Track, _ entry: String) {
        var new = t
        new.entry = entry
        if current?.id == t.id { current?.entry = entry }
        if let a = armed, a.id == t.id { armed?.id = new.id } else if arming != nil { disarm() }
        line.rename(t, entry)
        if let d = decks.removeValue(forKey: t.id) { decks[new.id] = d }
    }
    /// The app closes: what has sounded is told.
    func leave() {
        closeStretch(at: place.seconds)
        tellHeard()
    }
    func stop() {
        journal.end("stop", at: place.seconds)
        if let c = current, c.episode != nil { stood[c.video] = place.length - place.seconds < 2 ? 0 : place.seconds }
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
        line = Queue()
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
        var start = start
        if why != nil, let c = current, c.episode != nil {
            stood[c.video] = why?.ended == "end" ? 0 : place.seconds
        }
        if why != nil, start == 0 { start = resumes(t) }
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
            journal.begin(t, at: start, found ?? source, shuffle: deals, why: why.began)
        } else if !silent, why == nil, !fresh || journal.now == nil {
            journal.resumed(t, at: start, found ?? source, shuffle: deals)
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
        if t.episode != nil { d.pace = pace }
        decks[t.id] = d
        return d
    }
    /// The neighbours are kept ready, everything further is let go.
    private func prepare() {
        guard let current else { return }
        var near = Array(line.queued.prefix(1)) + line.ahead.lazy.filter(fine).prefix(2)
        if let b = line.last(before: line.at, where: fine) { near.append(line.order[b]) }
        if aside, let t = line.here { near.append(t) }
        // At the last song of a repeated list the first of the next round is made ready.
        if again == .all, counted, line.queued.isEmpty, line.next(where: fine) == nil,
            let n = anew()?.first(where: fine)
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
        let e: Error = !(e is Fault) && !d.filed && (far || net.currentPath.status != .satisfied) ? Fault.offline : e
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
                    // With nothing to go on to, the reason is told.
                    if line.next(where: fine) != nil || !line.queued.isEmpty || again == .all {
                        next(byItself: true)
                        return
                    }
                } else if back() {
                    return
                }
            }
        }
        // No line: on to the next song that lies on the disk. With none there it waits for the line, as before.
        if case Fault.offline = e, way > 0, playing, place.seconds < 1, line.queued.isEmpty,
            let i = line.next(where: { Shelf.shared.file($0.video) != nil })
        {
            aside = false
            line.go(to: i)
            begin(line.order[i], why: ("offline", "itself"))
            return
        }
        let cut: Bool
        switch e as? Fault {
        case .offline, .slow: cut = !d.filed
        default: cut = false
        }
        if cut, playing {
            let c = lostAt ?? .now
            lostAt = c
            cutOff = c
            // The Wi-Fi may stand and the line behind it be dead: macOS does not tell when that one is back.
            waits = Task { [weak self] in
                guard await lineBack(till: c + 180), let self, cutOff == c else { return }
                toggle()
                lostAt = c  // it may break again at once: the three minutes are counted from the first time
            }
        }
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
                    self.rounds.sounded(c, in: self.line.list, self.round, without: self.pale)
                    self.changed?()
                    if self.again == .all { self.prepare() }
                }
                // it played well since: the next break has its own second attempt
                if t.seconds > self.from + 10 { self.retried = nil }
                if t.seconds > self.from + 0.5 { self.lostAt = nil }
                if t.seconds > 0.5, self.misses > 0 || self.refused[self.current?.video ?? ""] != nil {
                    self.misses = 0
                    self.refused[self.current?.video ?? ""] = nil
                }
                if let l = p.currentItem?.duration.seconds, l.isFinite, l > 0, abs(l - self.place.length) > 0.01 {
                    self.place.length = l
                    // An episode's length is told in whole minutes.
                    if self.current?.seconds == 0 || self.current?.episode != nil {
                        self.current?.seconds = Int(l.rounded())
                    }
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
            MPNowPlayingInfoPropertyPlaybackRate: playing ? (t.episode == nil ? 1 : Double(pace)) : 0,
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
