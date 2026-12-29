import SwiftUI

// `canticum-cli COMMAND` from a terminal talks to the running app; with no words the app opens. (Finder and Xcode add
// words of their own that start with a dash.)
let words = Array(CommandLine.arguments.dropFirst())
if let w = words.first, !w.hasPrefix("-NS"), !w.hasPrefix("-Apple") { Control.ask(words) }
// By its link and with no words, from a terminal: the commands, not a second copy of the app at work on the same files.
if words.isEmpty, isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 { Control.ask(["help"]) }

// The lists, the downloads and the sign-ins are written by one copy at a time.
if !Control.listen() { Port.leaveToTheOther() }

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

struct Root: View {
    private var lib: Library { .shared }
    var body: some View {
        @Bindable var lib = Library.shared
        @Bindable var player = Library.shared.player
        // The window stays under what is open on the whole screen, so that its list is found scrolled as it was.
        ZStack {
            Main().opacity(lib.whole == nil ? 1 : 0).allowsHitTesting(lib.whole == nil).disabled(lib.whole != nil)
                .accessibilityHidden(lib.whole != nil)
            switch lib.whole {
            case .playlist(let id): Full(id: id)
            case .song: SongScreen()
            case nil: EmptyView()
            }
        }
        .modifier(Above())
        // Apple's own red, the nearest it has to YouTube Music's #FF0033, not the person's accent. The selection takes
        // it from the asset AccentColor.
        .tint(Color(nsColor: .systemRed))
        .alert(
            player.trouble?.title ?? "",
            isPresented: .init(get: { player.trouble != nil }, set: { if !$0 { player.trouble = nil } }),
            presenting: player.trouble
        ) { t in
            Button(t.signIn ? "Sign In" : "Try Again") { if t.signIn { lib.signIn(t.who) } else { lib.again() } }
                .keyboardShortcut(.defaultAction)
            if t.aged { Button("Check for Updates…") { Updates.shared.check() } }
            Button("Copy Error") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(t.report, forType: .string)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text($0.text)
        }
        .alert(
            lib.notice ?? "",
            isPresented: .init(
                get: { lib.notice != nil && player.trouble == nil }, set: { if !$0 { lib.notice = nil } })
        ) { Button("OK") {} }
        // Asked, because nothing brings it back. The name is in the question, so that a slip of the pointer is seen.
        .alert(
            "Delete the playlist “\(lib.doomed?.title ?? "")”?",
            isPresented: .init(get: { lib.doomed != nil }, set: { if !$0 { lib.doomed = nil } }), presenting: lib.doomed
        ) { p in
            Button("Delete", role: .destructive) { lib.delete(p) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It is deleted from YouTube Music too. This cannot be undone.")
        }
        .alert(
            lib.unloading.count == 1
                ? "Delete “\(lib.unloading.first?.title ?? "")”?" : "Delete \(lib.unloading.count) songs?",
            isPresented: .init(get: { !lib.unloading.isEmpty }, set: { if !$0 { lib.unloading = [] } }),
            presenting: lib.unloading.isEmpty ? nil : lib.unloading
        ) { l in
            Button("Delete", role: .destructive) { lib.unload(l) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("What was uploaded is deleted from YouTube Music. This cannot be undone.")
        }
        .alert(
            "Sign out of “\(lib.leaving?.name ?? "")”?",
            isPresented: .init(get: { lib.leaving != nil }, set: { if !$0 { lib.leaving = nil } }),
            presenting: lib.leaving
        ) { p in
            Button("Sign Out", role: .destructive) { lib.signOut(p) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its playlists leave this Mac. Nothing changes at YouTube Music, and downloaded songs stay.")
        }
    }
}

@MainActor final class Delegate: Shell, NSMenuDelegate {
    private var lib: Library { .shared }
    private var player: Player { lib.player }
    override var name: String { "Canticum" }
    override var least: NSSize { NSSize(width: 900, height: 420) }
    override var share: (CGFloat, CGFloat) { (0.6, 0.7) }
    // Over the queue on the whole screen its own keys are heard; the list under it is shut and takes nothing out while
    // something is over it.
    override var veiled: Bool { !(lib.whole == .song && lib.side == .queue) }

    // An artist's photo goes up to the very top; what scrolls under the bar is veiled by the lists themselves.
    override var clear: Bool { true }
    override func root(_: Library) -> AnyView { AnyView(Root()) }
    override func corner(_: Library) -> AnyView? {
        AnyView(Account(side: 28).padding(.trailing, 12).padding(.leading, 2).frame(maxHeight: .infinity))
    }
    func applicationDidFinishLaunching(_: Notification) { open() }
    override func began() {
        player.journal.note("open")
        player.journal.begun = { if $0.episode == nil, $0.upload == nil { Genres.shared.want([$0]) } }
        Task { await YouTube.shared.warm() }
        Task.detached(priority: .utility) { await Pictures.wake() }
        player.wake = { [weak self] in self?.lib.playOrPause() }
        Shelf.shared.go()
    }
    override func key(_ code: UInt16, _ m: NSEvent.ModifierFlags, again: Bool) -> Bool {
        guard m.isEmpty, player.current != nil else { return false }
        switch code {
        case 123: player.seek(player.place.seconds - 5)
        case 124: player.seek(player.place.seconds + 5)
        default: return false
        }
        return true
    }
    /// The window is gone and the music with it, but what was changed goes to YouTube first; no longer than half a
    /// minute.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        player.leave()
        player.journal.end("quit", at: player.place.seconds)
        player.journal.note("quit")
        lib.remember()
        let telling = Library.telling
        guard lib.changing || (telling != nil && player.current != nil) else { return .terminateNow }
        if player.playing { player.toggle() }
        Mini.end()
        window.orderOut(nil)
        Task {
            if let telling { _ = try? await within(3) { await telling.value } }
            let go = await finish(lib.changes) { await self.lib.settled() }
            if !go { window.makeKeyAndOrderFront(nil) }
            NSApp.reply(toApplicationShouldTerminate: go)
        }
        return .terminateLater
    }
    /// Links of YouTube Music from other apps.
    func application(_: NSApplication, open urls: [URL]) {
        for u in urls { if !lib.arrive(u, own: true) { lib.notice = "Canticum cannot open this link." } }
        Mini.leave()  // the window may be closed, or give its place to the small player
        NSApp.activate()
    }
    // What was added on a phone is seen on coming back, not oftener than once a minute.
    func applicationDidBecomeActive(_: Notification) {
        Updates.appOpened()
        Shelf.shared.look()
        if lib.refreshed < .now - 60 { lib.refresh() }
    }

    // MARK: menus

    override var signs: [NSMenuItem] {
        [item("Add Account…", #selector(addAccount)), item("Sign Out…", #selector(signOut))]
    }
    override var file: [NSMenuItem] {
        [
            item("New Playlist", #selector(new), "n"),
            item("New Playlist from Selection", #selector(newFrom), "n", [.command, .shift]),
            item("Rename Playlist", #selector(rename)), item("Change Cover…", #selector(cover)),
            item("Delete Playlist…", #selector(deleteList)), .separator(),
            item("Download", #selector(download)), item("Download All Playlists", #selector(downloadAll)),
            item("Show in Finder", #selector(find(inFinder:)), "r", [.command, .shift]),
        ]
    }
    override var view: [NSMenuItem] {
        let i = NSMenuItem(title: "Show in Sidebar", action: nil, keyEquivalent: "")
        let m = NSMenu(title: i.title)
        m.delegate = self
        i.submenu = m
        // The keys are Apple Music's.
        return [
            i, item("Playing Next", #selector(queue), "u", [.command, .option]),
            item("Lyrics", #selector(lyrics), "u", [.command, .control]),
            item("Find in This List", #selector(sift), "f", [.command, .option]), .separator(),
            item("Open Song Full Screen", #selector(openSong)),
            item("Open Playlist Full Screen", #selector(openFull), "f", [.command, .shift]),
        ]
    }
    /// What an account has, with a tick at what stands in the sidebar.
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        if m.title == "Sleep Timer" {
            if let s = player.sleep, s != .song {
                m.addItem(NSMenuItem(title: s.name, action: nil, keyEquivalent: ""))
                m.addItem(.separator())
            }
            for (n, t) in Player.Sleep.all {
                let i = item(t, #selector(sleep(_:)))
                i.representedObject = n
                i.state = n == player.sleep?.minutes ?? 0 ? .on : .off
                m.addItem(i)
            }
            return
        }
        for c in lib.people {
            if lib.people.count > 1 {
                if m.numberOfItems > 0 { m.addItem(.separator()) }
                m.addItem(.sectionHeader(title: c.name))
            }
            for s in Spot.all(Person(c.id)) {
                let i = item(s.name, #selector(showHide(_:)))
                i.representedObject = s.id
                i.state = lib.hidden.contains(s.id) ? .off : .on
                m.addItem(i)
            }
        }
    }
    override var controls: [NSMenuItem] {
        [
            item("Play", #selector(playPause), " ", []), item("Next", #selector(next), "\u{F703}"),
            item("Previous", #selector(previous), "\u{F702}"), .separator(),
            item("Shuffle", #selector(shuffle), "s", [.command, .option]), again, paced, asleep, .separator(),
            item("Volume Up", #selector(louder), "\u{F700}"), item("Volume Down", #selector(quieter), "\u{F701}"),
            item("Mute", #selector(mute), "\u{F701}", [.command, .option]), .separator(), item("Like", #selector(like)),
            item("Dislike", #selector(dislike)), .separator(), item("Go to Current Song", #selector(current), "l"),
        ]
    }
    override var windows: [NSMenuItem] { [item("Switch to MiniPlayer", #selector(mini), "m", [.command, .shift])] }
    /// Of an episode of a podcast; a song has none.
    private var paced: NSMenuItem {
        let i = NSMenuItem(title: "Speed", action: nil, keyEquivalent: "")
        let m = NSMenu(title: i.title)
        i.submenu = m
        for v in Player.paces {
            let x = item(Player.name(v), #selector(setPace(_:)))
            x.representedObject = v
            m.addItem(x)
        }
        return i
    }
    private var asleep: NSMenuItem {
        let i = NSMenuItem(title: "Sleep Timer", action: nil, keyEquivalent: "")
        let m = NSMenu(title: i.title)
        m.delegate = self
        i.submenu = m
        return i
    }
    private var again: NSMenuItem {
        let i = NSMenuItem(title: "Repeat", action: nil, keyEquivalent: "")
        let m = NSMenu(title: i.title)
        i.submenu = m
        for (a, n) in [(Again.off, "Off"), (.all, "All"), (.one, "One")] {
            let x = item(n, #selector(setAgain(_:)))
            x.representedObject = a.rawValue
            m.addItem(x)
        }
        return i
    }
    /// The playlist on the screen, once YouTube has it.
    private var list: Playlist? {
        if case .playlist(let id) = lib.screen, !lib.isWhole, let p = lib.playlist(id), !lib.isNew(p) { p } else { nil }
    }
    private var marked: [Track] {
        let p = lib.picked
        return lib.isWhole ? [] : lib.shown.filter { p.contains($0.id) }
    }
    override func allows(_ i: NSMenuItem) -> Bool? {
        // With the window closed what goes about in it would go unseen.
        if Mini.alone,
            [#selector(back), #selector(forward), #selector(previousTab), #selector(nextTab), #selector(closeOthers)]
                .contains(i.action)
        {
            return false
        }
        switch i.action {
        case #selector(playPause):
            i.title = player.playing ? "Pause" : "Play"
            return !typing && (player.current != nil || !lib.shown.isEmpty)
        // in a field ⌘ and an arrow go along the text
        case #selector(next), #selector(previous): return !typing && player.current != nil
        case #selector(shuffle):
            i.state = player.deals ? .on : .off
            return player.source?.isCast != true
        case #selector(sleep(_:)): return true
        case #selector(mini):
            i.title = Mini.shown ? "Switch from MiniPlayer" : Mini.alone ? "Show Canticum" : "Switch to MiniPlayer"
            return Mini.alone || player.current != nil
        case #selector(setAgain(_:)):
            i.state = i.representedObject as? String == player.again.rawValue ? .on : .off
            return true
        case #selector(setPace(_:)):
            i.state = i.representedObject as? Float == player.pace ? .on : .off
            return player.current?.episode != nil
        case #selector(like), #selector(dislike):
            guard let t = player.current, lib.active != nil else { return false }
            let on = lib.liking(t) == (i.action == #selector(like) ? .like : .dislike)
            let n = i.action == #selector(like) ? "Like" : "Dislike"
            i.title = on ? "Remove \(n)" : n
            return true
        case #selector(louder), #selector(quieter): return !typing
        case #selector(mute):
            i.title = player.muted ? "Sound On" : "Mute"
            return !typing
        case #selector(queue):
            i.state = lib.side == .queue ? .on : .off
            return !lib.people.isEmpty
        case #selector(lyrics):
            i.state = lib.side == .lyrics ? .on : .off
            return lib.side == .lyrics || lib.sung.lyrics != nil || lib.sung.failed
        case #selector(sift): return !lib.isWhole && lib.place != nil
        case #selector(signOut): return lib.active != nil
        case #selector(showHide(_:)): return true
        case #selector(current):
            switch player.source {
            case .playlist?, .disc?, .files?: return player.current != nil
            default: return false
            }
        case #selector(openSong): return player.current != nil && lib.whole != .song
        case #selector(downloadAll): return lib.playlists.contains { $0.mine && Shelf.shared.state($0.tracks) == .no }
        case #selector(download): return list.map { Shelf.shared.state($0.tracks) == .no } ?? false
        case #selector(find(inFinder:)): return marked.contains { Shelf.shared.file($0.video) != nil }
        case #selector(openFull): return list != nil
        case #selector(rename), #selector(deleteList), #selector(cover): return list?.mine == true
        case #selector(new): return lib.active != nil
        case #selector(newFrom): return !marked.isEmpty
        default: return nil
        }
    }
    @objc func addAccount() { lib.signIn(nil) }
    @objc func signOut() { lib.leaving = lib.active }
    @objc func setAgain(_ i: NSMenuItem) {
        if let a = (i.representedObject as? String).flatMap(Again.init) { player.setAgain(a) }
    }
    @objc func setPace(_ i: NSMenuItem) { if let v = i.representedObject as? Float { player.setPace(v) } }
    @objc func sleep(_ i: NSMenuItem) {
        if let n = i.representedObject as? Int { player.fallAsleep(.init(minutes: n)) }
    }
    override func reopenTab() {
        super.reopenTab()
        Mini.leave()
    }
    @objc func mini() { if Mini.alone { Mini.leave() } else { Mini.show(window) } }
    /// As in Apple Music: the window goes, the music plays on, and the app ends by Quit alone.
    override func lastClosed(_ w: NSWindow) { Mini.close(w) }
    override func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    /// Its picture in the Dock brings the window back.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        if Mini.alone {
            Mini.leave()
            return false
        }
        return true
    }
    @objc func louder() { player.loud(((player.volume + 0.05) * 20).rounded() / 20) }
    @objc func quieter() { player.loud(((player.volume - 0.05) * 20).rounded() / 20) }
    @objc func mute() { player.muted.toggle() }
    @objc func like() { if let t = player.current { lib.rate(t, .like) } }
    @objc func dislike() { if let t = player.current { lib.rate(t, .dislike) } }
    @objc func queue() {
        defer { Mini.leave() }
        withAnimation(Motion.move) { lib.side = lib.side == .queue && !Mini.alone ? nil : .queue }
    }
    @objc func lyrics() {
        defer { Mini.leave() }
        withAnimation(Motion.move) { lib.side = lib.side == .lyrics && !Mini.alone ? nil : .lyrics }
    }
    @objc func sift() {
        lib.askSearch += 1
        lib.reach = .here
    }
    @objc func cover() { if let list { lib.chooseCover(list) } }
    @objc func showHide(_ i: NSMenuItem) {
        if let k = i.representedObject as? String {
            withAnimation(Motion.move) { if lib.hidden.remove(k) == nil { lib.hidden.insert(k) } }
        }
    }
    @objc func new() { lib.new() }
    @objc func newFrom() { lib.new(with: marked) }
    @objc func rename() { lib.naming = list?.id }
    @objc func deleteList() { lib.doomed = list }
    @objc func download() { if let list { Shelf.shared.want(Shelf.shared.missing(list.tracks)) } }
    @objc func find(inFinder _: Any?) {
        let u = marked.compactMap { Shelf.shared.file($0.video)?.url }
        if !u.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(u) }
    }
    @objc func playPause() { lib.playOrPause() }
    @objc func next() { player.next() }
    @objc func previous() { player.previous() }
    @objc func shuffle() { player.setShuffle(!player.shuffle) }
    @objc func current() { lib.goToCurrent() }
    @objc func openFull() { if let list { lib.whole = .playlist(list.id) } }
    @objc func openSong() { if player.current != nil { lib.whole = .song } }
    @objc func downloadAll() { Shelf.shared.want(Shelf.shared.missing(lib.playlists.filter(\.mine).flatMap(\.tracks))) }
}
