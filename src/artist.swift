import SwiftUI
import Vision

/// The page of an artist: the photo and the face, each to be looked at whole, what is told of them, and the songs. It
/// all goes up together.
struct ArtistView: View {
    private var lib: Library { .shared }
    var artist: Artist, page: ArtistPage, source: Source
    @State private var seen: CGFloat = 0  // how far it is scrolled
    @State private var head: CGFloat = 0
    @State private var room = CGSize.zero
    @State private var bar: CGFloat = 52  // the unified toolbar; the true one is read below
    var body: some View {
        let s = lib.sheet(artist)
        Group {
            switch s.tab {
            case .songs:
                let l = lib.songs(artist)
                Scrolled(songs: l, all: l, source: source, kind: .artist) { top(s) }
            case .albums: covers(page.albums.all, s)
            case .singles: covers(page.singles.all, s)
            }
        }
        // Under the buttons the photo stands clear; the songs, when they get there, pass behind a veil. With a clear
        // title bar AppKit draws none itself.
        .overlay(alignment: .top) {
            Rectangle().fill(.bar).frame(height: bar).offset(y: -bar).opacity(min(1, max(0, (seen - head + 30) / 30)))
                .allowsHitTesting(false)
        }
        .onGeometryChange(for: CGSize.self) {
            CGSize(width: $0.size.width, height: $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom)
        } action: {
            room = $0
        }
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentInsets.top
        } action: {
            bar = $1
        }
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.visibleRect.minY + $0.contentInsets.top
        } action: {
            seen = $1
        }
        .onChange(of: s.tab, initial: true) { lib.more(artist, s.tab) }
    }
    private func top(_ s: Sheet) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtistHead(who: artist, p: page, sheet: s, room: room, bar: bar)
            let tabs = Sheet.Tab.allCases.filter { t in
                switch t {
                case .songs: true
                case .albums: !page.albums.all.isEmpty
                case .singles: !page.singles.all.isEmpty
                }
            }
            if tabs.count > 1 {
                Picker("Show", selection: Binding(get: { s.tab }, set: { s.tab = $0 })) {
                    ForEach(tabs, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize().padding(.horizontal, 20).padding(.vertical, 8)
            }
        }.onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            head = $0
        }
    }
    private func covers(_ l: [Disc], _ s: Sheet) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                top(s)
                Covers(tiles: l.map(Tile.disc))
            }
        }
    }
}

/// As on YouTube Music itself (it is to be bright, unlike Vidimus): the photo from edge to edge and from the very top,
/// under the toolbar, and on its fading foot the avatar, the name and the text.
struct ArtistHead: View {
    private var lib: Library { .shared }
    // the page's width and height, and how much of it the toolbar covers
    var who: Artist, p: ArtistPage, sheet: Sheet, room: CGSize, bar: CGFloat
    /// Big letters in a small window: beside the face stands the name alone, the buttons go under it.
    private var narrow: Bool { room.width < z(520) }
    private var side: CGFloat { narrow ? z(56) : z(84) }
    private static let gap: CGFloat = 14
    private static let foot: CGFloat = 14
    private static var least: CGFloat { 3 * z(18) }  // so much of the text lies on the photo's foot
    var body: some View {
        // Wide enough for a group, and never so tall that no song is seen under it.
        let told = !p.about.text.isEmpty
        let low = Self.foot + side + (narrow ? z(30) + Self.gap : 0) + (told ? Self.gap + Self.least : 0)
        // and the name never under the tabs
        let tall = max(320, z(230), bar + 12 + low, min(room.width / 1.9, room.height * 0.62)).rounded()
        // The name has one place, however long the text is: more of it goes down, nothing goes up.
        let top = tall - low
        ZStack(alignment: .top) {
            if let b = p.photo {
                Press(name: "Photo") {
                    lib.look(b, "\(p.artist.name) photo")
                } label: {
                    Photo(url: b, eye: (bar + top) / 2).frame(height: tall).mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: max(0, top - 90) / tall),
                                .init(color: .black.opacity(0.42), location: (top + 10) / tall),
                                .init(color: .black.opacity(0.16), location: (top + side) / tall),
                                .init(color: .clear, location: 1),
                            ], startPoint: .top, endPoint: .bottom))
                }
            }
            VStack(alignment: .leading, spacing: Self.gap) {
                HStack(spacing: 18) {
                    if let f = p.about.face {
                        Press(name: "Avatar") {
                            lib.look(f, p.artist.name)
                        } label: {
                            Round(url: f, side: side)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 12) {
                            Text(p.artist.name).font(.system(size: z(48), weight: .bold)).lineLimit(1)
                                .minimumScaleFactor(0.5)
                            if !sheet.opened { ProgressView().controlSize(.small) }
                        }
                        if let a = sheet.short ?? p.about.audience {
                            Text(a).font(.system(size: z(14), weight: .medium)).opacity(0.75)
                        }
                    }
                    Spacer(minLength: 0)
                    if !narrow { keys }
                }.frame(height: side)
                if narrow { HStack(spacing: 18) { keys }.frame(height: z(30)) }
                if told {
                    Telling(text: p.about.text, lead: z(18)).frame(
                        maxWidth: z(760), minHeight: Self.least, alignment: .topLeading)
                }  // a longer line is hard to read
                // a press beside a word or just under the text does not open the photo
            }.padding(.horizontal, 20).background { Color.clear.contentShape(Rectangle()).onTapGesture {} }
                .padding(.top, top).padding(.bottom, Self.foot)
        }.padding(.top, -bar)
    }
    @ViewBuilder private var keys: some View {
        // In a narrow page the signs alone, so that the name keeps its place.
        let bare = room.width < z(860)
        let songs = lib.songs(who)
        let from = Source.artist(who.id ?? who.name)
        if !songs.isEmpty {
            ForEach([false, true], id: \.self) { mixed in
                let n = mixed ? "Shuffle" : "Play"
                Button {
                    lib.player.play(all: songs, from, shuffled: mixed)
                } label: {
                    Pill(name: bare ? "" : n, icon: mixed ? "shuffle" : "play.fill", glass: true)
                }.buttonStyle(.plain).hand().help(n).accessibilityLabel(n)
            }
        }
        if p.artist.id != nil, lib.active != nil {
            let on = lib.follows(p.artist)
            Button {
                lib.follow(p.artist, p.about.face ?? p.art, !on)
            } label: {
                Pill(name: on ? "Subscribed" : "Subscribe", icon: on ? "checkmark" : nil, glass: true)
            }.buttonStyle(.plain).hand().help(on ? "Unsubscribe" : "Subscribe")
        }
    }
}

/// The photo cut to a strip by the faces on it: Google's own cut takes the middle and leaves a portrait without eyes
/// (seen 2026-12-26).
struct Photo: View {
    var url: String, eye: CGFloat  // where the faces are to stand, from the top
    @State private var shot: Pictures.Shot?
    var body: some View {
        GeometryReader { g in
            if let s = shot ?? Pictures.shared.shot(url) {
                let w = max(g.size.width, g.size.height * s.wide)
                let h = w / s.wide
                let up = min(max(0, h * s.focus - eye), h - g.size.height)
                Image(decorative: s.image, scale: 1).resizable().interpolation(.high).frame(width: w, height: h).offset(
                    x: (g.size.width - w) / 2, y: -up)
            } else {
                Rectangle().fill(.quaternary)
            }
        }.clipped().task(id: url) { await Pictures.shared.shoot(url) { shot = $0 } }
    }
}
extension Pictures {
    /// Apple's finder of faces is made ready by macOS for some 3.5 s, once for every new build of the app (measured
    /// 2026-12-26); asked at the launch, so that no photo waits for it.
    nonisolated static func wake() async {
        guard
            let c = CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let i = c.makeImage()
        else { return }
        _ = try? await DetectFaceRectanglesRequest().perform(on: i)
    }
    /// The light copy first, at once; the faces are looked for on it alone, so that the sharp one comes into the very
    /// same place.
    func shoot(_ url: String, _ show: (Shot) -> Void) async {
        if let s = shot(url) {
            show(s)
            return
        }
        guard let i = await picture(url, 640) else { return }
        let faces = await Task.detached { () -> Double in
            let found = ((try? await DetectFaceRectanglesRequest().perform(on: i)) ?? []).map(\.boundingBox).filter {
                $0.height > 0.03
            }
            // All of them together; Vision counts from the bottom.
            guard let top = found.map({ $0.origin.y + $0.height }).max(), let low = found.map(\.origin.y).min() else {
                return 0.42
            }
            return 1 - (top + low) / 2
        }.value
        if Task.isCancelled { return }
        show(Shot(image: i, focus: faces))
        guard let big = await picture(url, 2560), !Task.isCancelled else { return }
        let s = Shot(image: big, focus: faces)
        keep(s, url)
        show(s)
    }
    private func picture(_ url: String, _ wide: Int) async -> CGImage? {
        guard let u = URL(string: base(url) + "=w\(wide)-l90-rj"), let d = await bytes(u) else { return nil }
        return await Task.detached {
            guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(
                src, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 4096,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary)
        }.value
    }
}
