import SwiftUI
import CoreImage

/// What a cover gives to the whole screen: its colour, and itself blurred. Made away from the main thread, once for a
/// cover.
struct Paint: @unchecked Sendable, Equatable {  // @unchecked: a CGImage is never changed once made
    var back: Color, fore: Color, dark: Bool, deep: Bool  // deep: so dark that black on it is not seen
    var blur: CGImage?, shade = 0.0
    static let plain = Paint(back: Color(white: 0.12), fore: .white, dark: true, deep: true)

    private static func light(_ c: [Double]) -> Double {
        let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
    private static func pixels(_ g: CGImage, _ n: Int) -> [[Double]] {
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard
            let x = CGContext(
                data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return [] }
        x.interpolationQuality = .medium
        x.draw(g, in: CGRect(x: 0, y: 0, width: n, height: n))
        return stride(from: 0, to: px.count, by: 4).map { i in (0..<3).map { Double(px[i + $0]) / 255 } }
    }
    /// The colour most of the cover is painted with: the fullest of the 4 x 4 x 4 boxes of colour, its own mean. The
    /// mean of a motley cover is mud.
    static func colour(_ url: String?) async -> Paint? {
        guard let i = await Pictures.shared.load(url, 88),
            let g = i.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        let boxes = Dictionary(grouping: pixels(g, 44)) { $0.reduce(0) { $0 * 4 + min(3, Int($1 * 4)) } }
        guard let most = boxes.max(by: { $0.value.count < $1.value.count })?.value else { return nil }
        var c = (0..<3).map { k in most.reduce(0) { $0 + $1[k] } / Double(most.count) }
        if light(c) > 0.6 {
            return Paint(back: Color(.sRGB, red: c[0], green: c[1], blue: c[2]), fore: .black, dark: false, deep: false)
        }
        while 1.05 / (light(c) + 0.05) < 4.5 { c = c.map { $0 * 0.96 } }  // white stands 4.5 : 1 on it
        return Paint(
            back: Color(.sRGB, red: c[0], green: c[1], blue: c[2]), fore: .white, dark: true, deep: light(c) < 0.05)
    }
    /// The cover itself for a ground: spread from the centre over the screen and blurred, so that the big shapes stay
    /// and the letters go.
    /// Over it as much black as makes white stand 4.5 : 1 on its lightest place.
    static func ground(_ url: String?) async -> Paint? {
        guard let i = await Pictures.shared.load(url, 240),
            let g = i.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        return await Task.detached {
            let c = CIImage(cgImage: g)
            // A small picture is enough under such a blur: 4 % of its width.
            guard
                let b = CIContext().createCGImage(
                    c.clampedToExtent().applyingGaussianBlur(sigma: c.extent.width * 0.04).cropped(to: c.extent),
                    from: c.extent)
            else { return nil }
            let top = pixels(b, 24)
            var s = 0.0
            while s < 0.9, top.contains(where: { 1.05 / (light($0.map { $0 * (1 - s) }) + 0.05) < 4.5 }) { s += 0.02 }
            var p = plain
            p.blur = b
            p.shade = s
            return p
        }.value
    }
}

struct Leave: View {
    var body: some View {
        Button {
            Library.shared.leave()
        } label: {
            Image(systemName: "xmark").font(.system(size: z(17), weight: .semibold)).frame(width: z(44), height: z(44))
                .background(.primary.opacity(0.14), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).hand().help("Leave Full Screen (Esc)").accessibilityLabel("Leave Full Screen")
    }
}

/// The song on the whole screen: its cover, its line, the keys; beside them, if wanted, its words. Nothing else moves.
struct SongScreen: View {
    private var lib: Library { .shared }
    @State private var paint = Paint.plain
    var body: some View {
        let p = lib.player
        let t = p.current
        GeometryReader { g in
            let words = lib.side == .lyrics && (lib.sung.lyrics != nil || lib.sung.failed)
            let next = lib.side == .queue
            let two = words || next
            let side = min(
                g.size.height * 0.6, g.size.width * (two ? 0.4 : 0.7), max(200, g.size.height - y(300)),
                two ? g.size.width * 0.5 - 2 * (z(44) + 48) : .infinity
            ).rounded()  // beside the words the cross keeps its corner to itself
            ZStack(alignment: .topLeading) {
                paint.back
                if let b = paint.blur {
                    Image(decorative: b, scale: 1).resizable().interpolation(.high).scaledToFill().frame(
                        width: g.size.width, height: g.size.height
                    ).clipped()
                    Color.black.opacity(paint.shade)
                }
                VStack(spacing: 0) {
                    Large(url: t?.art, side: side)
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t?.title ?? "").font(.system(size: y(30), weight: .bold)).lineLimit(1)
                            Text(p.fault ?? t?.artist ?? "").font(.system(size: y(20), weight: .medium)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        LikeKeys(size: y(20), on: AnyShapeStyle(.white), off: AnyShapeStyle(.white.opacity(0.5)))
                            .padding(.trailing, -8)
                    }.contentShape(.rect).contextMenu {
                        if let t {
                            SongMenu(
                                songs: [t], list: [t], source: p.source ?? .search(""), inPlaylist: nil, playing: true)
                        }
                    }.padding(.top, 28)
                    Scrub {
                        Line(
                            part: $0, height: 7, rest: AnyShapeStyle(.white.opacity(0.28)), done: AnyShapeStyle(.white))
                    }.frame(height: y(27)).padding(.top, 14)
                    HStack {
                        Text(clock(p.place.told(t)))
                        Spacer()
                        Text(t?.time ?? "")
                    }.font(.system(size: y(14), weight: .medium).monospacedDigit())
                    // Under a cover made small by the words beside it the keys are smaller too, or the speaker lay over
                    // Previous.
                    let k = min(1, side / y(450))
                    ZStack {
                        Keys(side: y(30) * k, big: y(46) * k, gap: y(34) * k)
                        HStack(spacing: 0) {
                            let on = AnyShapeStyle(.white)
                            let off = AnyShapeStyle(.white.opacity(0.5))
                            SideKey(side: .lyrics, size: y(20) * k, on: on, off: off).padding(.leading, -8)
                            SideKey(side: .queue, size: y(20) * k, on: on, off: off)
                            VolumeKey(size: y(1.4) * k, ink: on, dim: off)
                            Spacer()
                            SleepKey(size: y(20) * k, on: on)
                            PaceKey(size: y(18) * k, on: on, off: off)
                            // Episodes are not shuffled, and the speed takes the place.
                            if lib.player.source?.isCast != true {
                                ShuffleKey(size: y(20) * k, on: on, off: off)
                            }
                            AgainKey(size: y(20) * k, on: on, off: off)
                        }.padding(.trailing, -10)
                    }.padding(.top, 10)
                }.frame(width: side).frame(width: two ? g.size.width * 0.5 : g.size.width, height: g.size.height)
                if next {
                    QueueView().padding(.vertical, 36).frame(width: g.size.width * 0.4, height: g.size.height).offset(
                        x: g.size.width * 0.52
                    ).transition(.opacity)
                }
                // The words fade out towards the top and the bottom of the screen: they come from nowhere and go
                // nowhere.
                if words {
                    LyricsView(size: y(34)).frame(width: g.size.width * 0.42, height: g.size.height).mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.02), .init(color: .black, location: 0.16),
                                .init(color: .black, location: 0.84), .init(color: .clear, location: 0.98),
                            ], startPoint: .top, endPoint: .bottom)
                    ).offset(x: g.size.width * 0.5).transition(.opacity)
                }
                Leave().padding(36)
            }
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark).ignoresSafeArea()
        .task(id: t?.art) {
            let n = await Paint.ground(t?.art)
            if !Task.isCancelled { paint = n ?? .plain }
        }
        .onChange(of: t == nil) { if t == nil { lib.leave() } }
    }
}
/// A big cover: the one already on the screen stands until the sharp one has come.
struct Large: View {
    let url: String?, side: CGFloat
    @State private var image: NSImage? = nil
    init(url: String?, side: CGFloat) {
        self.url = url
        self.side = side
    }
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.white.opacity(0.1))
            }
        }
        .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            let small = [1400, 544, 240, 88, 76, 64].lazy.compactMap { Pictures.shared.ready(url, $0) }.first
            if let small { image = small }
            let i = await Pictures.shared.load(url, 1400)
            if !Task.isCancelled { image = i ?? small }  // no cover at all: never the one before
        }
    }
}

/// A playlist on the whole screen, in the colour of its own cover: the list is the player, the playing line fills as
/// the song goes.
struct Full: View {
    private var lib: Library { .shared }
    var id: String
    @State private var paint = Paint.plain

    var body: some View {
        let songs = lib.songs(id)
        let p = lib.player
        let c = paint
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(songs) { line($0, songs, c).id($0.id) } }.padding(.bottom, 24)
            }
            .scrollIndicators(.never)
            .safeAreaInset(edge: .top, spacing: 0) { head(c) }
            .safeAreaInset(edge: .bottom, spacing: 0) { foot(c) }
            .onChange(of: id, initial: true) {
                if let t = p.current, p.source == .playlist(id) { scroll.scrollTo(t.id, anchor: .center) }
            }
            .onChange(of: p.current?.id) {
                if let t = p.current, p.source == .playlist(id) { withAnimation(Motion.move) { scroll.scrollTo(t.id) } }
            }
        }
        .background(c.back).foregroundStyle(c.fore).environment(\.colorScheme, c.dark ? .dark : .light)
        .ignoresSafeArea()
        .task(id: id) {
            let n = await Paint.colour(lib.playlist(id)?.art)
            if !Task.isCancelled { paint = n ?? .plain }
        }
    }
    private func head(_ c: Paint) -> some View {
        HStack(spacing: 14) {
            Leave().padding(.trailing, 6)
            // All of that account's, Liked Music too; more than fit are scrolled.
            ScrollViewReader { way in
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(lib.playlists.filter { $0.who == lib.playlist(id)?.who }) { p in
                            let on = p.id == id
                            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                            Button {
                                lib.open(.playlist(p.id))
                                lib.whole = .playlist(p.id)
                            } label: {
                                Cover(url: p.art, side: z(44)).overlay(
                                    shape.strokeBorder(c.fore.opacity(on ? 1 : 0.28), lineWidth: on ? 3 : 1))
                            }
                            .buttonStyle(.plain).hand().accessibilityLabel(p.title).help(p.title).id(p.id)
                        }
                    }.padding(2)
                }.scrollIndicators(.never).onAppear { way.scrollTo(id) }
            }.fixedSize(horizontal: lib.playlists.filter { $0.who == lib.playlist(id)?.who }.count < 13, vertical: true)
            Text(lib.playlist(id)?.title ?? "").font(.system(size: z(24), weight: .bold)).padding(.leading, 10)
            Spacer()
        }
        .padding(.horizontal, 40).padding(.top, 44).padding(.bottom, 16).background(c.back)
    }
    /// What plays, from whatever list, and the keys.
    private func foot(_ c: Paint) -> some View {
        let p = lib.player
        return ZStack {
            HStack(spacing: 12) {
                if let t = p.current {
                    Cover(url: t.art, side: z(44))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.system(size: z(16), weight: .bold)).lineLimit(1)
                        Text(p.fault ?? t.artist).font(.system(size: z(14), weight: .medium)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: 360).contentShape(.rect).onTapGesture { if p.current != nil { lib.whole = .song } }.frame(
                maxWidth: .infinity, alignment: .leading)
            Keys(side: z(22), big: z(34), gap: z(20))
            HStack(spacing: 0) {
                Spacer()
                VolumeKey(size: z(1.4), ink: AnyShapeStyle(c.fore), dim: AnyShapeStyle(c.fore.opacity(0.45)))
                ShuffleKey(size: z(20), on: AnyShapeStyle(c.fore), off: AnyShapeStyle(c.fore.opacity(0.45)))
                AgainKey(size: z(20), on: AnyShapeStyle(c.fore), off: AnyShapeStyle(c.fore.opacity(0.45)))
            }
        }.padding(.horizontal, 40).padding(.vertical, 18).background(c.back)
    }
    private func line(_ t: Track, _ songs: [Track], _ c: Paint) -> some View {
        let p = lib.player
        let on = p.current?.id == t.id && p.source == .playlist(id)
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            if on {
                Image(systemName: p.playing ? "speaker.wave.2.fill" : "pause.fill").font(
                    .system(size: z(16), weight: .semibold)
                ).frame(width: z(22), alignment: .leading)
            }
            Text(t.title).font(.system(size: z(24), weight: .bold)).lineLimit(1).layoutPriority(1)
            Text(on ? p.fault ?? t.artist : t.artist).font(.system(size: z(16), weight: .medium)).lineLimit(1)
            Spacer(minLength: 20)
            Group { if on { Left() } else { Text(t.time) } }.font(
                .system(size: z(16), weight: .medium).monospacedDigit())
        }
        .opacity(p.refused[t.video] == nil ? 1 : 0.4)
        .padding(.horizontal, 40).frame(height: z(48))
        .background { if on { Fill(part: p.place.part, c: c) } }
        .contentShape(.rect).hand()
        .overlay {
            // The playing line is dragged along to move in the song; the others are only pressed.
            if on { Scrub(least: 4) { _ in Color.clear }.onTapGesture { p.press() } }
        }
        .onTapGesture { if !on { p.play(t, from: songs, .playlist(id)) } }
        .contextMenu { SongMenu(songs: [t], list: songs, source: .playlist(id), inPlaylist: id) }
        .accessibilityAddTraits(.isButton)
    }
    struct Fill: View {
        var part: Double, c: Paint
        var body: some View {
            // On a nearly black cover (#222) black would not be seen: there the line is lighter, not darker.
            let ink = c.deep ? Color.white : .black
            let a = c.deep ? (0.08, 0.2) : c.dark ? (0.18, 0.42) : (0.06, 0.16)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    ink.opacity(a.0)
                    ink.opacity(a.1).frame(width: g.size.width * part)
                }
            }
        }
    }
    struct Left: View {
        private var lib: Library { .shared }
        var body: some View {
            let p = lib.player.place
            Text("−" + clock(max(0, Int((p.length - p.shown).rounded()))))
        }
    }
}
