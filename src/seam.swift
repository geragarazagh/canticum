import AVFoundation

/// Where a song's own sound begins and ends, in its seconds. What YouTube's encoder has put round it is left out: up to
/// 10 ms of nothing before the first
/// sound and 55 ms after the last (measured on two albums whose songs run into one another), a gap that is heard where
/// the music goes on over the seam.
/// A silence longer than that is the musician's and stays.
struct Ends: Sendable, Equatable { var head: Double, tail: Double }

enum Seam {
    /// How far from the edge a silence is still taken for the encoder's.
    private static let before = 0.03, after = 0.1

    /// A song that lies on the disk.
    static func ends(_ u: URL) -> Ends? {
        guard let a = part(u, last: false), let z = part(u, last: true) else { return nil }
        return Ends(
            head: quiet(a.loud, a.rate, before, 0.003), tail: z.length - quiet(z.loud.reversed(), z.rate, after, 0.01))
    }
    /// A song that comes from YouTube: its first piece and its last are enough, some 300 KB each; the head goes before
    /// both, or they are no files.
    static func ends(_ s: YouTube.Sound) async -> Ends? {
        let spans = (s.list ?? "").split(separator: "\n").compactMap {
            $0.firstMatch(of: #/([0-9]+)@([0-9]+)/#).flatMap { m in Int(m.1).flatMap { n in Int(m.2).map { ($0, n) } } }
        }
        guard spans.count > 1, let head = await get(s.file, spans[0]) else { return nil }
        func piece(_ p: (Int, Int)) async -> URL? {
            guard let d = await get(s.file, p) else { return nil }
            let u = FileManager.default.temporaryDirectory.appending(path: "canticum-" + UUID().uuidString + ".mp4")
            return (try? (head + d).write(to: u)) == nil ? nil : u
        }
        async let one = piece(spans[1])
        async let two = piece(spans[spans.count - 1])
        let (first, last) = await (one, two)
        defer { for u in [first, last] { if let u { try? FileManager.default.removeItem(at: u) } } }
        guard let first, let last, let a = part(first, last: false), let z = part(last, last: true),
            let t = try? await AVURLAsset(url: first).loadTracks(withMediaType: .audio).first
        else { return nil }
        // The index counts the encoder's run-up too; the player leaves it out, as the file says it should.
        let run = (try? await t.load(.segments).first { !$0.isEmpty }?.timeMapping.source.start.seconds) ?? 0
        return Ends(
            head: quiet(a.loud, a.rate, before, 0.003),
            tail: s.length - run - quiet(z.loud.reversed(), z.rate, after, 0.01))
    }
    private static func get(_ u: URL, _ p: (Int, Int)) async -> Data? {
        var r = URLRequest(url: u)
        r.setValue("bytes=\(p.0)-\(p.0 + p.1 - 1)", forHTTPHeaderField: "Range")
        r.timeoutInterval = 20
        guard let (d, a) = try? await bareNet.data(for: r), (a as? HTTPURLResponse)?.statusCode == 206, d.count == p.1
        else { return nil }
        return d
    }
    /// The first or the last fifth of a second, each sample by the louder of its channels.
    private static func part(_ u: URL, last: Bool) -> (loud: [Float], rate: Double, length: Double)? {
        guard let f = try? AVAudioFile(forReading: u), f.length > 0 else { return nil }
        let rate = f.processingFormat.sampleRate
        let n = min(f.length, Int64(rate * 0.2))
        f.framePosition = last ? f.length - n : 0
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n)),
            (try? f.read(into: b, frameCount: AVAudioFrameCount(n))) != nil, let c = b.floatChannelData,
            b.frameLength > 0
        else { return nil }
        return (
            (0..<Int(b.frameLength)).map { i in
                (0..<Int(f.processingFormat.channelCount)).reduce(0) { max($0, abs(c[$1][i])) }
            }, rate, Double(f.length) / rate
        )
    }
    /// Seconds of nothing at the edge, `x` going inwards. Nothing is what lies 20 dB under the music just behind it and
    /// under `top` in any case: −50 dB before a
    /// song, for that is passed over; −40 dB after one, where the encoder rings on, for there nothing is cut and the
    /// next song only begins over it.
    /// All of it as quiet as that: the song itself is silent there.
    private static func quiet(_ x: some Collection<Float>, _ rate: Double, _ most: Double, _ top: Float) -> Double {
        let n = Int(rate * most)
        let inner = x.dropFirst(n).prefix(Int(rate * 0.05))
        guard !inner.isEmpty else { return 0 }
        let music = (inner.reduce(0) { $0 + $1 * $1 } / Float(inner.count)).squareRoot()
        let least = min(top, max(0.00003, music / 10))
        return x.prefix(n).enumerated().first { $0.element >= least }.map { Double($0.offset) / rate } ?? 0
    }
}
