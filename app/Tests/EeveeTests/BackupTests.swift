import Foundation
import Testing
@testable import Eevee

@MainActor
struct BackupTests {
    private func store() throws -> (UserDefaults, String) {
        let name = "backup-" + UUID().uuidString
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func onlyHarmlessSettingsGoIn() throws {
        let (store, name) = try store()
        defer { store.removePersistentDomain(forName: name) }
        store.set("thalia", forKey: "voice")
        store.set(true, forKey: "answersAloud")
        store.set("sk-secret", forKey: "ownAddress")
        store.set(["a": 1], forKey: "computers")
        #expect(Set(Backup.kept(in: store).keys) == ["voice", "answersAloud"])
        for never in ["ownAddress", "computers", "keysWanted", "updatesItself", "learns"] { #expect(!Backup.settings.contains(never)) }
    }

    @Test func whatIsSetHereStaysAndUnknownThingsAreIgnored() throws {
        let (store, name) = try store()
        defer { store.removePersistentDomain(forName: name) }
        store.set("asteria", forKey: "voice")
        let it = Backup(store: store)
        var sent: [String: Any] = [:]
        it.send = { _, message in sent = message }
        it.open(URL(filePath: "/tmp/a.eeveebackup"), words: "plum tractor")
        #expect(it.busy && sent["path"] as? String == "/tmp/a.eeveebackup")
        it.came(["id": "someone else", "added": ["chats": 9]])
        #expect(it.busy)
        it.came(["id": sent["id"]!, "added": ["chats": 2, "facts": 1, "routines": 0, "settings": ["voice": "thalia", "textSize": 3, "evil": "x", "name": ["a"]]] as [String: Any]])
        #expect(it.state == .back("Added 2 chats and 1 fact.", reopen: true))
        #expect(store.string(forKey: "voice") == "asteria" && store.integer(forKey: "textSize") == 3)
        #expect(store.object(forKey: "evil") == nil && store.object(forKey: "name") == nil)
    }

    @Test func aFailureAndARestartAreSaid() throws {
        let (store, name) = try store()
        defer { store.removePersistentDomain(forName: name) }
        let it = Backup(store: store)
        var id = ""
        it.send = { _, message in id = message["id"] as? String ?? "" }
        it.save(to: URL(filePath: "/tmp/a"), words: "plum tractor")
        it.came(["id": id, "problem": "No room."])
        #expect(it.state == .failed("No room."))
        it.stopped()
        #expect(it.state == .failed("No room."))
        it.save(to: URL(filePath: "/tmp/a"), words: "plum tractor")
        it.stopped()
        #expect(!it.busy && it.state != .still)
        #expect(Backup.says([:]) == "Everything in it was here already.")
    }
}
