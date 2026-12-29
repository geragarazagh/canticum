import SwiftUI

extension Library {
    // MARK: the accounts

    func hand(to p: Person) {
        if active != p { active = p }
        speak()
    }
    /// The sound is asked for in the name of the one whose list it is.
    func speak() {
        let p = active
        Task { await YouTube.shared.speak(as: p) }
    }
    func signIn(_ p: Person?) {
        SignIn.show(p) { [weak self] all in
            guard let self, let p = all.first else { return }
            people = Person.cards
            signed.formUnion(all)
            told = []
            Task {
                await YouTube.shared.renew()
                self.hand(to: p)
                self.refreshing?.cancel()
                await self.refreshing?.value
                self.again()
            }
        }
    }
    func askOut(_ p: Person) { leaving = p }
    /// The account and all that is kept of it here goes; at Google nothing changes, and the songs on the disk stay.
    func signOut(_ p: Person) {
        changes.forget(p.id)
        if !Session.remove(p) { tell("The Keychain has kept the sign-in of \(p.name).") }
        Person.remove(p)
        people = Person.cards
        signed.remove(p)
        if case .playlist(let id)? = player.source, playlist(id)?.who == p { player.stop() }
        refreshing?.cancel()
        has[p] = nil
        feeds[p] = nil
        keepHas()
        hidden = hidden.filter { !$0.hasPrefix(p.id + " ") }
        ratings = ratings.filter { !$0.key.hasPrefix(p.id + " ") }
        sure.removeAll { $0.who == p }
        keep()
        undo.removeAllActions()
        if active == p { active = people.first.map { Person($0.id) } }
        playlists.removeAll { $0.who == p }
        tidy()
        remember()
        if people.isEmpty {
            player.stop()
            nav.go(.nowhere)
        }
        Task { await YouTube.shared.renew() }
        speak()
    }
}
