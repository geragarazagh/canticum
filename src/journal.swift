import AudioToolbox
import AppKit

/// Everything that is heard and done here, a line of JSON each, to sum up a month or a year. A line holds what
/// happened, never a judgement of it: what a skip is, what counts as heard, is decided by the one who reads
/// (stats.swift), so that a better question can still be asked of an old line. One file a month in the app's folder;
/// nothing leaves this Mac, and nothing is written until it is asked for (`Journal.on`).
struct Heard: Codable, Sendable {
    /// Something done while the song was on. `t` in seconds since `at`, `pos` where the song was.
    struct Act: Codable, Sendable {
        var t: Double
        var what: String
        var pos: Double
        var to: Double?
        var by: String?
        var note: String?
    }
    struct From: Codable, Sendable {
        var kind: String
        var id: String?
        var title: String?
    }
    var kind = "play"
    var at: String  // with the clock's own zone: an evening stays an evening after a journey
    var until: String
    var video: String, title: String, artists: [String], artistIDs: [String?]
    var album: String?, albumID: String?, released: String?, plays: Int?
    var length: Double  // of the song
    var from: Double, to: Double  // the places in it where this hearing began and ended
    var heard = 0.0  // seconds that truly sounded: without pauses and leaps
    var wait: Double?  // from the press to the sound
    var list: From?
    var shuffle: Bool
    var began: String  // chosen, list (a whole playlist played), next, previous, itself, queued, resumed
    // end, next, previous, another, stop, quit, left (paused and not taken up again for half an hour), refused, crash
    var ended: String?
    // whose hand: window, keys, media keys (headphones too), terminal; in December 2026 the iPhone as well
    var by: String?, endedBy: String?
    var view: String  // front, full (screen), behind
    var output: String?, volume: Double?  // the Mac's own: what it plays through, how loud
    var kbps = 0, disk = false
    var episode: Bool?  // of a podcast
    var acts: [Act] = []
    var app: String
}

@MainActor final class Journal {
    nonisolated static let folder = AppFolder.url.appending(path: "Journal")
    private(set) var now: Heard?
    /// What a list is called: the player itself does not know.
    var named: (Source) -> Heard.From = { _ in .init(kind: "?") }
    var full: () -> Bool = { false }
    var begun: (Track) -> Void = { _ in }
    private var since = Date.now, paused: Date?, last = 0.0, saved = Date.distantPast
    private var unwritten: [Data] = []  // a full disk: they go with the next line
    // the present song, every ten seconds, so that a crash loses no more than that
    private let draft = folder.appending(path: "now.json")
    private static let app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

    /// Off at first: what a person listens to is written down only for one who asked for it, `canticum-cli log on`.
    nonisolated static var on: Bool { settings.bool(forKey: "log") }
    func turn(_ on: Bool, at pos: Double) {
        if !on { end("stop", at: pos) }
        settings.set(on, forKey: "log")
    }

    init() {
        if var h = Disk.read(Heard.self, draft) {
            h.ended = "crash"
            write(h)
        }
    }

    // MARK: whose hand

    private static var hand: String?
    static func by<T>(_ who: String, _ f: () -> T) -> T {
        let old = hand
        hand = who
        defer { hand = old }
        return f()
    }
    private static var who: String {
        hand ?? ([.keyDown, .keyUp].contains(NSApp?.currentEvent?.type) ? "keys" : "window")
    }

    // MARK: a song

    func begin(_ t: Track, at pos: Double, _ source: Source?, shuffle: Bool, why: String) {
        end("another", at: pos)
        guard Self.on else { return }
        since = .now
        paused = nil
        last = pos
        let (o, v) = Speaker.now()
        now = Heard(
            at: Self.stamp(since), until: Self.stamp(since), video: t.video, title: t.title,
            artists: t.artists.map(\.name), artistIDs: t.artists.map(\.id), album: t.album, albumID: t.albumID,
            released: t.released, plays: t.plays,
            length: Double(t.seconds), from: pos, to: pos, list: source.map(named), shuffle: shuffle, began: why,
            by: why == "itself" ? nil : Self.who,
            view: full() ? "full" : NSApp?.isActive == true ? "front" : "behind", output: o, volume: v, app: Self.app)
        if t.episode != nil { now?.episode = true }
        save()
        begun(t)
    }
    /// The clock of the sound, five times a second.
    func tick(_ pos: Double, _ length: Double, kbps: Int, disk: Bool) {
        guard now != nil else { return }
        let step = pos - last
        last = pos
        if step > 0, step < 1 {
            now!.heard += step
            if now!.wait == nil { now!.wait = max(0, (Date.now.timeIntervalSince(since) - now!.heard).rounded2) }
        }
        now!.to = pos
        now!.kbps = kbps
        now!.disk = disk
        if length > 0 { now!.length = length }
        if saved < .now - 10 {
            look()
            save()
        }
    }
    /// `note`: what stopped it, if not a hand.
    func paused(at pos: Double, _ note: String? = nil) {
        act("pause", at: pos, note: note, byHand: note == nil)
        paused = .now
    }
    /// Taken up again. After half an hour it is another hearing, or a night would lie inside a song.
    func resumed(_ t: Track, at pos: Double, _ source: Source?, shuffle: Bool) {
        if let p = paused, p < .now - 1800 { end("left", at: pos, p) }
        if now == nil {
            begin(t, at: pos, source, shuffle: shuffle, why: "resumed")
        } else {
            act("resume", at: pos)
            paused = nil
        }
    }
    /// `told`: the line already says why (the song begun again).
    func sought(from: Double, to: Double, told: Bool) {
        last = to
        if told { return }
        // A held arrow or a drag is one leap, not forty.
        if let a = now?.acts.last, a.what == "seek", Date.now.timeIntervalSince(since) - a.t < 2 {
            now!.acts[now!.acts.count - 1].to = to.rounded2
            return
        }
        act("seek", at: from, to: to)
    }
    func act(_ what: String, at pos: Double, to: Double? = nil, note: String? = nil, byHand: Bool = true) {
        guard now != nil else { return }
        now!.acts.append(
            .init(
                t: Date.now.timeIntervalSince(since).rounded2, what: what, pos: pos.rounded2, to: to?.rounded2,
                by: byHand ? Self.who : nil, note: note))
        save()
    }
    func end(_ why: String, at pos: Double, _ when: Date = .now) {
        guard var h = now else { return }
        now = nil
        h.to = pos
        h.ended = why
        h.until = Self.stamp(when)
        h.endedBy = ["end", "left", "refused"].contains(why) ? nil : Self.who
        write(h)
    }
    private func look() {
        let (o, v) = Speaker.now()
        if o != now?.output {
            act("output", at: last, note: o, byHand: false)
            now?.output = o
        }
        if let v, abs(v - (now?.volume ?? -1)) > 0.004 {
            act("volume", at: last, to: v, byHand: false)
            now?.volume = v
        }
    }
    private func save() {
        saved = .now
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        now?.until = Self.stamp(.now)
        Disk.write(now, draft)
    }
    private func write(_ h: Heard) {
        var h = h
        h.from = h.from.rounded2
        h.to = h.to.rounded2
        h.heard = h.heard.rounded2
        h.length = h.length.rounded2
        put(h)
        try? FileManager.default.removeItem(at: draft)
    }

    // MARK: everything else that is done

    func note(_ kind: String, _ what: [String: String?] = [:]) {
        put(["kind": kind, "at": Self.stamp(.now), "by": Self.who].merging(what.compactMapValues { $0 }) { a, _ in a })
    }
    private func put(_ v: some Encodable) {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard Self.on, let d = try? e.encode(v) else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        unwritten.append(d + Data("\n".utf8))
        let u = Self.folder.appending(path: Self.stamp(.now).prefix(7) + ".jsonl")
        if Disk.append(unwritten.reduce(Data(), +), u, surely: true) { unwritten = [] }
    }
    nonisolated static func stamp(_ d: Date) -> String {
        d.formatted(
            Date.ISO8601FormatStyle(timeZone: .current).year().month().day().timeZone(separator: .colon).time(
                includingFractionalSeconds: false))
    }
}
extension Double { var rounded2: Double { (self * 100).rounded() / 100 } }

/// What the Mac plays through and how loud, as the volume keys know it.
@MainActor enum Speaker {
    private static func at(
        _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain) }
    private static let whole = kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        out = kAudioDevicePropertyScopeOutput, system = AudioObjectID(kAudioObjectSystemObject)
    private static func read<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ v: T) -> T? {
        var a = a
        var v = v
        var n = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(id, &a, 0, nil, &n, $0) } == noErr
            ? v : nil
    }
    private static var device: AudioObjectID? {
        read(system, at(kAudioHardwarePropertyDefaultOutputDevice), AudioObjectID(0)).flatMap { $0 == 0 ? nil : $0 }
    }
    static func now() -> (name: String?, volume: Double?) {
        guard let id = device else { return (nil, nil) }
        let name = read(id, at(kAudioObjectPropertyName), nil as Unmanaged<CFString>?).flatMap {
            $0?.takeRetainedValue() as String?
        }
        return (
            name,
            read(id, at(kAudioDevicePropertyMute, out), UInt32(0)) == 1
                ? 0 : read(id, at(whole, out), Float32(0)).map { Double($0).rounded2 }
        )
    }
}
