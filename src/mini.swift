import SwiftUI

/// The player alone, small, over the windows of other apps: the cover, the song, its line and three keys. The window
/// itself is away meanwhile;
/// a press on the cover brings it back, the cross in its corner puts it away too, and the music plays on with no window
/// at all, as it does when the window itself is closed.
@MainActor final class Mini: NSPanel {
    private static var shared: Mini?
    /// Hidden with the whole app (⌘H) it is still the one that is there.
    private(set) static var shown = false
    /// The window is away, whether the small player is there or nothing at all.
    private(set) static var alone = false { didSet { Library.shared.away = alone } }
    private unowned let main: NSWindow

    static func show(_ main: NSWindow) {
        if !fromFull(main, { show(main) }) { put(main, small: true) }
    }
    /// The window was closed: nothing is left on the screen, and the music plays on.
    static func close(_ main: NSWindow) {
        if !fromFull(main, { close(main) }) { put(main, small: false) }
    }
    /// From the system's full screen the window would leave an empty desk behind: it comes out of it first. true: it
    /// is on its way out, and `then` follows.
    private static func fromFull(_ main: NSWindow, _ then: @escaping @MainActor () -> Void) -> Bool {
        guard main.styleMask.contains(.fullScreen) else { return false }
        if waits != nil { return true }
        waits = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification, object: main, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if let w = waits {
                    NotificationCenter.default.removeObserver(w)
                    waits = nil
                    then()
                }
            }
        }
        main.toggleFullScreen(nil)
        return true
    }
    private static func put(_ main: NSWindow, small: Bool) {
        Library.shared.leaveWhole()
        let m = shared ?? Mini(main)
        shared = m
        shown = small
        alone = true
        seen = Seen()
        follow()
        guard small else {
            main.orderOut(nil)
            return
        }
        // Made anew each time: a view kept while hidden hears of the pages changed meanwhile only when it is shown, and
        // would leave at once.
        m.contentView = NSHostingView(rootView: MiniView())
        m.fit()
        m.orderFrontRegardless()
        main.orderOut(nil)
    }
    private static var waits: (any NSObjectProtocol)?
    /// `aside`: the window was not asked for, so it comes back behind the others and covers nothing.
    static func leave(aside: Bool = false) {
        guard alone, let m = shared else { return }
        shown = false
        alone = false
        m.orderOut(nil)
        m.contentView = nil
        if aside {
            m.main.orderBack(nil)
        } else {
            m.main.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }
    /// Out of sight, and the music plays on; its picture in the Dock, or the same key, brings the window.
    static func away() {
        guard shown, let m = shared else { return }
        shown = false
        m.orderOut(nil)
        m.contentView = nil
    }
    /// The app is ending.
    static func end() {
        away()
        alone = false
    }

    // MARK: what brings the window by itself

    /// Watched here and not in the view, which is no more once the small player is put away.
    private struct Seen: Equatable {
        var told: Bool, over: Bool, asked: [Bool], pages: [Int], side: Side?, reveal: String?
        @MainActor init() {
            let l = Library.shared
            let p = l.player
            told = p.trouble != nil || l.notice != nil
            over = p.current == nil
            asked = [l.naming != nil, l.doomed != nil, l.leaving != nil, l.whole != nil, !l.unloading.isEmpty]
            pages = [l.called, l.askSearch]
            side = l.side
            reveal = l.reveal
        }
    }
    private static var seen: Seen?, turn = 0
    private static func follow() {
        turn += 1
        let mine = turn
        withObservationTracking {
            _ = Seen()
        } onChange: {
            Task { @MainActor in if mine == turn { changed() } }
        }
    }
    private static func changed() {
        guard alone, let was = seen else { return }
        let n = Seen()
        seen = n
        // Told or asked something: the window has it. A page asked for from a menu stands there as well.
        if n.told, !was.told {
            leave(aside: true)
            NSApp.requestUserAttention(.informationalRequest)
        }
        // The list is over, and the small player has nothing to show.
        else if n.over, !was.over, shown {
            leave(aside: true)
        } else if zip(n.asked, was.asked).contains(where: { $0 && !$1 }) || n.pages != was.pages || n.side != was.side
            || (n.reveal != nil && n.reveal != was.reveal)
        {
            leave()
        } else {
            follow()
        }
    }

    private init(_ w: NSWindow) {
        main = w
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 80), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        allowsToolTipsWhenApplicationIsInactive = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        title = "MiniPlayer"
        animationBehavior = .utilityWindow
        // `force`: a window that cannot be resized is otherwise put by its top with the height it was made with, a few
        // points lower at every launch.
        if !setFrameUsingName("Mini", force: true), let v = (w.screen ?? .main)?.visibleFrame {
            setFrameOrigin(NSPoint(x: v.maxX - frame.width - 20, y: v.minY + 20))
        }
        setFrameAutosaveName("Mini")
    }
    override var canBecomeKey: Bool { true }
    override func performClose(_: Any?) { Mini.away() }
    /// As big as the zoom makes it, its corner where it was, and never off the screen.
    private func fit() {
        guard let n = contentView?.fittingSize else { return }
        setFrame(
            Desk.fit(NSRect(x: frame.minX, y: frame.minY, width: n.width, height: n.height), on: screen), display: true)
    }
}

struct MiniView: View {
    private var lib: Library { .shared }
    @State private var over = false
    @State private var loud = false  // the pointer is on the speaker or its line
    @GestureState private var from: Float?
    var body: some View {
        let p = lib.player
        let t = p.current
        let round = RoundedRectangle(cornerRadius: z(18), style: .continuous)
        VStack(spacing: z(2)) {
            HStack(spacing: z(10)) {
                Button {
                    Mini.leave()
                } label: {
                    Cover(url: t?.art, side: z(48)).overlay {
                        if over {
                            ZStack {
                                RoundedRectangle(cornerRadius: z(4)).fill(.black.opacity(0.5))
                                Image(systemName: "macwindow").font(.system(size: z(15), weight: .semibold))
                                    .foregroundStyle(.white)
                            }.transition(.opacity)
                        }
                    }.contentShape(.rect)
                }.buttonStyle(.plain).hand().help("Open Canticum").accessibilityLabel("Open Canticum")
                ZStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t?.title ?? "").font(.system(size: z(13), weight: .semibold)).lineLimit(1)
                        Text(p.fault ?? t?.artist ?? "").font(.system(size: z(12))).foregroundStyle(
                            .primary.opacity(0.8)
                        ).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading).help(
                        t.map { "\($0.title)\n\(p.fault ?? $0.artist)" } ?? ""
                    ).opacity(turning ? 0 : 1)
                    if turning { volume }
                }
                speaker
                // the sign, not the place to press it, ends where the line does
                Keys(side: z(14), big: z(21), gap: 0).padding(.trailing, -z(5))
            }
            Scrub {
                Line(
                    part: t == nil ? 0 : $0, height: z(4), rest: AnyShapeStyle(.primary.opacity(0.32)),
                    done: AnyShapeStyle(.tint))
            }.frame(height: z(16)).disabled(t == nil)
        }
        .padding(.horizontal, z(12)).padding(.top, z(10)).padding(.bottom, z(4)).frame(width: z(356)).contentShape(
            round
        )
        .glassEffect(.regular, in: round).tint(Color(nsColor: .systemRed))
        .contextMenu {
            if let t {
                SongMenu(songs: [t], list: [t], source: p.source ?? .search(""), inPlaylist: nil, playing: true)
            }
        }
        .overlay(alignment: .topLeading) { if over { cross.transition(.opacity) } }
        .onHover {
            over = $0
            if !$0 { loud = false }
        }.animation(Motion.over, value: over).animation(Motion.over, value: turning)
    }
    private var turning: Bool { loud || from != nil }
    /// As on a notification: only while the pointer is on it.
    private var cross: some View {
        Button {
            Mini.away()
        } label: {
            Image(systemName: "xmark").font(.system(size: z(9), weight: .bold)).frame(width: z(20), height: z(20))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).glassEffect(.regular, in: Circle()).hand().help("Hide MiniPlayer").accessibilityLabel(
            "Hide MiniPlayer"
        ).padding(z(4))
    }
    private var heard: Float { lib.player.muted ? 0 : lib.player.volume }
    private var speaker: some View {
        let p = lib.player
        let n = heard == 0 ? "Sound On" : "Mute"
        return Button {
            if p.volume == 0 { p.loud(0.5) } else { p.muted.toggle() }
        } label: {
            Image(systemName: heard == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: Double(heard))
                .font(.system(size: z(13), weight: .medium)).turns(heard == 0 ? "0" : "1").frame(
                    width: z(24), height: z(36)
                ).contentShape(.rect)
        }
        .buttonStyle(.plain).hand().help(n).accessibilityLabel(n).onHover { if $0 { loud = true } }.padding(
            .trailing, -z(6))
    }
    /// The loudness takes the place of the names while the pointer is there: a column over the speaker, as in the
    /// window, would be cut by the panel's edge.
    /// Dragged from where it is, it never jumps to the pointer.
    private var volume: some View {
        GeometryReader { g in
            Line(
                part: Double(heard), height: z(5), rest: AnyShapeStyle(.primary.opacity(0.32)),
                done: AnyShapeStyle(.tint)
            ).contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0).updating($from) { _, s, _ in if s == nil { s = heard } }.onChanged {
                        d in if let f = from { lib.player.loud(f + Float(d.translation.width / max(1, g.size.width))) }
                    })
        }
        .frame(height: z(36)).hand().onHover { loud = $0 }.transition(.opacity)
        .accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(heard * 100))%")
        .accessibilityAdjustableAction { lib.player.loud(heard + ($0 == .increment ? 0.05 : -0.05)) }
    }
}
