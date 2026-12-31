import AVFoundation
import Foundation
import Testing
import UIKit
@testable import EeveePhone

@MainActor private final class PretendMac {
    var asked: [[String: Any]] = [], on = true, holds: Set<String> = [], cuts = 0, old = false
    private(set) var receipts: [Int] = []
    lazy var files: MacFiles = MacFiles(on: { self.on }) { self.hear($0) }
    static let plan: [String: Any] = ["piece": 3.2, "film": 9.7, "sound": 9.7, "sounds": [["id": "a0", "rate": 40_000, "channels": 2], ["id": "a1", "rate": 128_000, "channels": 2]],
                                      "films": [["id": "v0", "rate": 130_000, "width": 426, "height": 240, "fps": 30.0], ["id": "v2", "rate": 800_000, "width": 854, "height": 480, "fps": 30.0], ["id": "v3", "rate": 1_800_000, "width": 1280, "height": 720, "fps": 30.0]]]

    func words(_ what: String) -> [[String: Any]] { asked.filter { $0["file"] as? String == what } }

    private func hear(_ words: [String: Any]) {
        if let got = words["got"] as? Int { receipts.append(got); return }
        asked.append(words)
        guard let what = words["file"] as? String, let n = words["n"] as? Int, !holds.contains(what), what != "stop", what != "rank" else { return }
        Task { answer(what, n, words) }
    }

    func answer(_ what: String, _ n: Int, _ words: [String: Any]) {
        func send(_ d: Data) { files.came(withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } + d) }
        switch what {
        case "film" where old: files.ended(["file": n, "problem": "Eevee on your Mac doesn't know how to do that yet."])
        case "film": files.ended(["file": n, "film": Self.plan, "rate": 1_000_000.0])
        case "piece":
            let whole = Self.piece(words["tier"] as? String ?? "", words["part"] as? Int ?? 0), rest = whole.dropFirst(words["skip"] as? Int ?? 0)
            send(Data(rest.prefix(rest.count / 2)))
            if cuts > 0 { cuts -= 1; on = false; files.lost(); Task { try? await Task.sleep(for: .milliseconds(100)); on = true }; return }
            send(Data(rest.dropFirst(rest.count / 2)))
            files.ended(["file": n, "rate": 1_000_000.0])
        case "picture": send(Self.picture); files.ended(["file": n])
        default: files.ended(["file": n])
        }
    }

    static func piece(_ tier: String, _ n: Int) -> Data { Data(String(repeating: "\(tier)/\(n) ", count: 9000).utf8) }
    static let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 30)) }
}

@MainActor private func until(_ check: () -> Bool) async throws {
    for _ in 0..<500 where !check() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(check())
}

private func file(_ name: String, _ kind: String) -> MacFile { MacFile(["name": name, "path": "/x/\(name)", "kind": kind, "size": 5, "changed": 1.0])! }

@MainActor @Test func aFilmsPlanBecomesPlaylists() throws {
    let plan = try #require(FilmPlan(PretendMac.plan))
    #expect(plan.first(for: 300_000)?.id == "v0" && plan.first(for: 4_000_000)?.id == "v2" && plan.first(for: 20_000_000)?.id == "v3" && plan.first(for: 1000)?.id == "v0")
    let lines = plan.master(from: plan.films[1]).split(separator: "\n").map(String.init)
    #expect(lines.filter { $0.hasSuffix(".m3u8") } == ["v2.m3u8", "v0.m3u8", "v3.m3u8"] && lines.count { $0.contains("CHANNELS=\"2\"") } == 2)
    #expect(lines.contains { $0.contains("854x480") && $0.contains("AUDIO=\"a1\"") } && lines.contains { $0.contains("426x240") && $0.contains("AUDIO=\"a0\"") })
    let list = try #require(plan.list("v2")), times = list.split(separator: "\n").filter { $0.hasPrefix("#EXTINF") }
    #expect(times == ["#EXTINF:3.20000,", "#EXTINF:3.20000,", "#EXTINF:3.20000,", "#EXTINF:0.10000,"] && list.contains("v2/3.m4s") && list.hasSuffix("#EXT-X-ENDLIST\n") && plan.list("v9") == nil)
    let song = try #require(FilmPlan(["piece": 3.2, "sound": 60.0, "sounds": [["id": "a0", "rate": 40_000], ["id": "a1", "rate": 128_000]]]))
    #expect(!song.master(from: song.sounds[1]).contains("RESOLUTION") && song.master(from: song.sounds[1]).contains("a1.m3u8"))
    for bad: [String: Any] in [[:], ["piece": 0.0, "film": 5.0], ["piece": 3.2, "film": 9.0, "films": [["id": "../x", "rate": 5]]], ["piece": 3.2, "film": Double.infinity, "films": [["id": "v0", "rate": 5]]]] { #expect(FilmPlan(bad) == nil) }
}

@MainActor @Test(.timeLimit(.minutes(1))) func onlyThePlayerGetsPieces() async throws {
    let mac = PretendMac(), film = file("a.mov", "film"), url = try await mac.files.server.address(film)
    #expect(url.host() == "127.0.0.1" && url.pathComponents.count == 4 && url.pathComponents[1].count == 32)
    func get(_ url: URL) async throws -> (Int, Data) { let (d, r) = try await URLSession.shared.data(from: url); return ((r as? HTTPURLResponse)?.statusCode ?? 0, d) }
    let base = url.deletingLastPathComponent()
    #expect(String(decoding: try await get(url).1, as: UTF8.self).hasPrefix("#EXTM3U"))
    let one = try await get(base.appending(path: "v2/1.m4s")), start = try await get(base.appending(path: "a1/start.mp4"))
    #expect(one == (200, PretendMac.piece("v2", 1)) && start == (200, PretendMac.piece("a1", -1)))
    try await until { mac.words("piece").contains { $0["part"] as? Int == 2 && $0["rank"] as? Int == 1 } }
    let before = mac.words("piece").count
    let again = try await get(base.appending(path: "v2/1.m4s")).1
    #expect(again == PretendMac.piece("v2", 1) && mac.words("piece").count == before)
    for wrong in ["v2/4.m4s", "v2/-2.m4s", "v7/0.m4s", "v2/../../x", "v2", "x.m3u8"] { #expect(try await get(base.appending(path: wrong)).0 == 404, "\(wrong)") }
    let port = try #require(url.port), other = String(repeating: "0", count: 32)
    for wrong in ["/", "/\(other)/\(url.pathComponents[2])/film.m3u8", "/\(url.pathComponents[1])/\(other)/film.m3u8"] { #expect(try await get(#require(URL(string: "http://127.0.0.1:\(port)\(wrong)"))).0 == 404, "\(wrong)") }
    try await mac.files.server.restart()
    #expect(try await get(base.appending(path: "v0/0.m4s")).1 == PretendMac.piece("v0", 0))
    #expect((mac.receipts.last ?? 0) > 0 && mac.receipts == mac.receipts.sorted())
}

@MainActor @Test(.timeLimit(.minutes(1))) func aLostLinkGoesOnWhereItStopped() async throws {
    let mac = PretendMac()
    mac.cuts = 2
    let data = try await mac.files.data(.init(key: "k", what: "piece", more: ["path": "/x", "tier": "v0", "part": 5], again: true), rank: 0)
    #expect(data == PretendMac.piece("v0", 5) && mac.words("piece").count == 3)
    #expect(mac.words("piece").compactMap { $0["skip"] as? Int } == [0, data.count / 2, data.count * 3 / 4])
    mac.on = false
    await #expect(throws: MacFiles.Problem.self) { try await mac.files.items("places") }
}

@MainActor @Test(.timeLimit(.minutes(1))) func twoWhoWantTheSameShareItAndTheUrgentOneSpeedsItUp() async throws {
    let mac = PretendMac(), shot = file("b.jpg", "picture")
    mac.holds = ["picture"]
    let ahead = Task { try await mac.files.picture(shot, size: 900, rank: 2) }
    try await until { mac.words("picture").count == 1 }
    let now = Task { try await mac.files.picture(shot, size: 900, rank: 0) }
    try await until { mac.words("rank").count == 1 }
    #expect(mac.words("rank").first?["rank"] as? Int == 0)
    ahead.cancel()
    let first = try #require(mac.words("picture").first)
    mac.answer("picture", try #require(first["n"] as? Int), first)
    let made = try await now.value
    #expect(made.size.width > 0 && mac.words("picture").count == 1 && mac.words("stop").isEmpty)
    #expect(mac.files.known(shot, size: 900) != nil && mac.files.known(shot, size: 100) == nil)
    let gone = Task { try await mac.files.picture(shot, size: 901, rank: 2) }
    try await until { mac.words("picture").count == 2 }
    gone.cancel()
    try await until { mac.words("stop").count == 1 }
}

@MainActor @Test(.timeLimit(.minutes(1))) func neighboursArePreparedAndLeftAlone() async throws {
    let mac = PretendMac(), all = [file("1.jpg", "picture"), file("2.mov", "film"), file("3.jpg", "picture"), file("4.mov", "film"), file("5.jpg", "picture")], ahead = Ahead(files: mac.files)
    ahead.look(at: all[2].id, in: all)
    try await until { mac.words("piece").count >= 8 && mac.words("picture").contains { $0["path"] as? String == "/x/5.jpg" } }
    #expect(Set(mac.words("piece").compactMap { $0["path"] as? String }) == ["/x/2.mov", "/x/4.mov"] && mac.words("piece").allSatisfy { $0["rank"] as? Int == 2 && ($0["part"] as? Int ?? 9) < 1 })
    let before = mac.words("piece").count
    _ = try await mac.files.server.address(all[3])
    #expect(mac.words("piece").count == before)
    ahead.stop()
}

@MainActor @Test(.timeLimit(.minutes(1))) func anOlderMacStillPlaysTheOldWay() async throws {
    let mac = PretendMac()
    mac.old = true
    let film = Film(file("a.mov", "film"), from: mac.files)
    film.player.isMuted = true
    try await until { film.player.currentItem != nil }
    #expect(film.problem.isEmpty)
    film.player.isMuted = true
    try await until { mac.words("part").count > 0 }
    film.stop()
    #expect(film.player.currentItem == nil)
}
