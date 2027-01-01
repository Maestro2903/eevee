import AVKit
import Network
import SwiftUI

struct FilmPlan: Equatable {
    struct Tier: Equatable { let id: String, rate: Int, width: Int, height: Int, channels: Int, fps: Double }
    let piece: Double, film: Double, sound: Double, hevc: Bool
    let films: [Tier], sounds: [Tier]

    init?(_ d: [String: Any]) {
        func tiers(_ name: String) -> [Tier] {
            (d[name] as? [[String: Any]] ?? []).compactMap { t in
                guard let id = t["id"] as? String, id.count < 5, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), let rate = t["rate"] as? Int, rate > 0 else { return nil }
                return Tier(id: id, rate: rate, width: t["width"] as? Int ?? 0, height: t["height"] as? Int ?? 0, channels: t["channels"] as? Int ?? 2, fps: t["fps"] as? Double ?? 30)
            }
        }
        (piece, film, sound) = (d["piece"] as? Double ?? 0, d["film"] as? Double ?? 0, d["sound"] as? Double ?? 0)
        (films, sounds) = (film > 0 ? tiers("films") : [], sound > 0 ? tiers("sounds") : [])
        hevc = d["hevc"] as? Bool ?? true
        guard piece >= 1, film < 1_000_000, sound < 1_000_000, !films.isEmpty || !sounds.isEmpty else { return nil }
    }

    func voice(for tier: Tier) -> Tier? { tier.rate < 500_000 ? sounds.first : sounds.dropFirst().first ?? sounds.first }
    private func whole(_ t: Tier) -> Int { t.rate + (voice(for: t)?.rate ?? 0) }

    func peak(_ t: Tier) -> Double { Double(whole(t) * 11 / 10) }

    func first(for rate: Double) -> Tier? {
        guard !films.isEmpty else { return sounds.last { Double($0.rate) < rate * 0.6 } ?? sounds.first }
        return films.last { Double(whole($0)) * piece < rate } ?? films.first
    }

    func count(_ tier: Tier) -> Int { max(1, Int((((tier.height > 0 ? film : sound) - 0.05) / piece).rounded(.up))) }

    func master(from first: Tier?) -> String {
        var out = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-INDEPENDENT-SEGMENTS"]
        if films.isEmpty {
            for t in sounds.sorted(by: { a, b in a == first && b != first }) { out += ["#EXT-X-STREAM-INF:BANDWIDTH=\(t.rate * 11 / 10),AVERAGE-BANDWIDTH=\(t.rate),CODECS=\"mp4a.40.2\"", "\(t.id).m3u8"] }
            return out.joined(separator: "\n") + "\n"
        }
        for t in Set(films.compactMap { voice(for: $0)?.id }).sorted() {
            guard let sound = sounds.first(where: { $0.id == t }) else { continue }
            out.append("#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"\(t)\",NAME=\"Sound\",DEFAULT=YES,AUTOSELECT=YES,CHANNELS=\"\(sound.channels)\",URI=\"\(t).m3u8\"")
        }
        for t in films.sorted(by: { a, b in a == first && b != first }) {
            let voice = voice(for: t), level = max(t.width, t.height) <= 1280 ? 93 : t.fps > 31 ? 123 : 120
            out.append("#EXT-X-STREAM-INF:BANDWIDTH=\(whole(t) * 11 / 10),AVERAGE-BANDWIDTH=\(whole(t)),RESOLUTION=\(t.width)x\(t.height),FRAME-RATE=\(String(format: "%.3f", t.fps)),CODECS=\"\(hevc ? "hvc1.1.6.L\(level).B0" : level == 93 ? "avc1.64001F" : level == 123 ? "avc1.64002A" : "avc1.640028")\(voice == nil ? "" : ",mp4a.40.2")\"" + (voice.map { ",AUDIO=\"\($0.id)\"" } ?? ""))
            out.append("\(t.id).m3u8")
        }
        return out.joined(separator: "\n") + "\n"
    }

    func list(_ id: String) -> String? {
        guard let t = (films + sounds).first(where: { $0.id == id }) else { return nil }
        let long = t.height > 0 ? film : sound, count = count(t)
        var out = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(Int(piece.rounded(.up)))", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-MAP:URI=\"\(id)/start.mp4\""]
        for n in 0..<count { out += [String(format: "#EXTINF:%.5f,", n == count - 1 ? max(0.05, long - Double(n) * piece) : piece), "\(id)/\(n).m4s"] }
        return (out + ["#EXT-X-ENDLIST"]).joined(separator: "\n") + "\n"
    }
}

@MainActor
final class FilmServer {
    private struct Open { let file: MacFile, plan: FilmPlan; var first: FilmPlan.Tier?; var chosen = Date.now }

    private let files: MacFiles
    private let secret = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    private var listener: NWListener?
    private var port: NWEndpoint.Port?
    private var open: [String: Open] = [:]
    private var visits: [ObjectIdentifier: Visit] = [:]
    private let path = NWPathMonitor()
    private(set) var served = Date.now
    private var near: [String: Int] = [:]
    private var ahead: [String: [String: (id: UUID, work: Task<Void, Never>)]] = [:]

    init(files: MacFiles) { self.files = files; path.start(queue: .main) }

    var busy: Bool { visits.values.contains { $0.busy } }

    private var kind: String { path.currentPath.isExpensive ? "speed.mobile" : "speed.wifi" }
    private var measured: [String: Double] = [:]

    func learn(_ rate: Double) {
        measured[kind] = rate
        UserDefaults.standard.set(rate, forKey: kind)
    }

    var rate: Double {
        let kept = measured[kind] ?? UserDefaults.standard.double(forKey: kind)
        let known = kept > 0 ? kept * 8 : path.currentPath.isExpensive ? 1_200_000 : 4_000_000
        return path.currentPath.isConstrained ? min(known, 700_000) : path.currentPath.isExpensive ? min(known, 5_500_000) : known
    }

    private static func name(_ file: MacFile) -> String { MacFiles.key(file, "film") }

    private func plan(_ file: MacFile, rank: Int) async throws -> FilmPlan {
        let name = Self.name(file)
        if let known = open[name] {
            if Date.now.timeIntervalSince(known.chosen) > 30 { open[name] = Open(file: file, plan: known.plan, first: known.plan.first(for: rate)) }
            return known.plan
        }
        if rank == 0 { for t in Self.guess(rate) { fetchAhead(file, t, 0, rank: 0); fetchAhead(file, t, -1, rank: 0) } }
        let words = try await files.ask("film", ["path": file.path], rank: rank).1
        guard let plan = (words["film"] as? [String: Any]).flatMap(FilmPlan.init) else { throw MacFiles.Problem(errorDescription: "That film couldn’t be played.") }
        while open.count > 60, let old = open.filter({ near[$0.value.file.path] == nil }).min(by: { $0.value.chosen < $1.value.chosen }) { open[old.key] = nil }
        open[name] = Open(file: file, plan: plan, first: plan.first(for: rate))
        return plan
    }

    func best(_ file: MacFile) -> Double {
        guard let plan = open[Self.name(file)]?.plan else { return 0 }
        return plan.films.map(plan.peak).last { $0 <= rate * 0.85 } ?? 0
    }

    private static func guess(_ rate: Double) -> [String] {
        let ladder = [("v0", 170_000.0, "a0"), ("v1", 390_000, "a0"), ("v2", 928_000, "a1"), ("v3", 1_928_000, "a1"), ("v4", 4_128_000, "a1")]
        return ladder.last { $0.1 * 3.2 < rate }.map { [$0.0, $0.2] } ?? ["v0", "a0"]
    }

    private func fetchAhead(_ file: MacFile, _ tier: String, _ n: Int, rank: Int) {
        let wish = wish(file, tier, n)
        guard !files.has(wish) else { return }
        let id = UUID()
        ahead[file.path]?[wish.key]?.work.cancel()
        ahead[file.path, default: [:]][wish.key] = (id, Task { [weak self] in
            _ = try? await self?.files.data(wish, rank: rank)
            if self?.ahead[file.path]?[wish.key]?.id == id { self?.ahead[file.path]?[wish.key] = nil }
        })
    }

    func address(_ file: MacFile) async throws -> URL {
        let plan = try await plan(file, rank: 0)
        if near[file.path] == nil, let first = open[Self.name(file)]?.first {
            for t in [first] + (first.height > 0 ? [plan.voice(for: first)].compactMap { $0 } : []) { fetchAhead(file, t.id, 0, rank: 0); fetchAhead(file, t.id, -1, rank: 0) }
        }
        try await listen()
        guard let port, let url = URL(string: "http://127.0.0.1:\(port.rawValue)/\(secret)/\(MacFiles.hash(Self.name(file)))/film.m3u8") else { throw MacFiles.Problem(errorDescription: "That film couldn’t be played.") }
        return url
    }

    func warm(_ file: MacFile) async {
        guard let plan = try? await plan(file, rank: 2), let first = open[Self.name(file)]?.first else { return }
        let tiers = [first] + (first.height > 0 ? [plan.voice(for: first)].compactMap { $0 } : [])
        await withTaskGroup(of: Void.self) { all in
            for t in tiers { for n in first.rate < 1_000_000 && plan.count(t) > 1 ? [-1, 0, 1] : [-1, 0] { all.addTask { @MainActor in _ = try? await self.files.data(self.wish(file, t.id, n), rank: 2) } } }
        }
    }

    func leave(_ file: MacFile) { ahead.removeValue(forKey: file.path)?.values.forEach { $0.work.cancel() }; near[file.path] = nil; Task { _ = try? await files.ask("leave", ["path": file.path], rank: 0) } }

    private func wish(_ file: MacFile, _ tier: String, _ n: Int) -> MacFiles.Wish {
        MacFiles.Wish(key: MacFiles.key(file, "\(tier)/\(n)"), what: "piece", more: ["path": file.path, "tier": tier, "part": n, "near": near[file.path] ?? 0], again: true)
    }

    private func listen() async throws {
        if let listener, case .ready = listener.state { return }
        try await restart()
    }

    func restart() async throws {
        if let old = listener {
            old.cancel()
            for _ in 0..<100 { if case .cancelled = old.state { break }; try await Task.sleep(for: .milliseconds(5)) }
        }
        for wanted in [port, port, port, nil] {
            if let new = try? await start(on: wanted ?? .any) { (listener, port) = (new, new.port); return }
            try await Task.sleep(for: .milliseconds(60))
        }
        (listener, port) = (nil, nil)
        throw MacFiles.Problem(errorDescription: "That film couldn’t be played.")
    }

    private func start(on port: NWEndpoint.Port) async throws -> NWListener? {
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        how.allowLocalEndpointReuse = true
        let new = try NWListener(using: how)
        new.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.met(c) } }
        new.start(queue: .main)
        for _ in 0..<200 {
            switch new.state {
            case .ready: return new
            case .failed, .cancelled, .waiting: new.cancel(); return nil
            default: try await Task.sleep(for: .milliseconds(5))
            }
        }
        new.cancel()
        return nil
    }

    private func met(_ connection: NWConnection) {
        let visit = Visit(connection) { [weak self] in self?.answer($0) } gone: { [weak self] in self?.visits[$0] = nil }
        visits[ObjectIdentifier(visit)] = visit
        visit.begin()
    }

    private func answer(_ asked: String) -> Visit.Answer? {
        served = .now
        let parts = asked.split(separator: "?")[0].split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == secret, let one = open.first(where: { MacFiles.hash($0.key) == parts[1] })?.value else { return nil }
        if parts.count == 3 {
            guard parts[2].hasSuffix(".m3u8") else { return nil }
            let id = String(parts[2].dropLast(5))
            return (id == "film" ? one.plan.master(from: one.first) : one.plan.list(id)).map { .text($0) }
        }
        guard parts.count == 4, let tier = (one.plan.films + one.plan.sounds).first(where: { $0.id == parts[2] }) else { return nil }
        let n = parts[3] == "start.mp4" ? -1 : Int(parts[3].dropLast(4)) ?? -2
        guard n >= -1, n < one.plan.count(tier) else { return nil }
        if n >= 0 { near[one.file.path] = n }
        defer { if n >= 0, n + 1 < one.plan.count(tier) { fetchAhead(one.file, tier.id, n + 1, rank: 1) } }
        return .film(files.stream(wish(one.file, tier.id, n), rank: 0))
    }
}

@MainActor
final class Visit {
    enum Answer { case text(String), film(AsyncThrowingStream<Data, Error>) }

    private let connection: NWConnection
    private let answer: (String) -> Answer?
    private let gone: (ObjectIdentifier) -> Void
    private var got = Data()
    private var work: Task<Void, Never>?
    var busy: Bool { work != nil }

    init(_ connection: NWConnection, answer: @escaping (String) -> Answer?, gone: @escaping (ObjectIdentifier) -> Void) { (self.connection, self.answer, self.gone) = (connection, answer, gone) }

    func begin() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { switch state { case .failed, .cancelled: self?.end(); default: break } }
        }
        connection.start(queue: .main)
        read()
    }

    private func end() {
        work?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        gone(ObjectIdentifier(self))
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, over, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data { self.got.append(data) }
                if over || error != nil || self.got.count > 32_768 { self.end(); return }
                self.next()
                self.read()
            }
        }
    }

    private func next() {
        guard work == nil, let head = got.range(of: Data("\r\n\r\n".utf8)) else { return }
        let line = String(decoding: got[..<head.lowerBound].prefix(while: { $0 != 13 }), as: UTF8.self).split(separator: " ")
        got = Data(got[head.upperBound...])
        guard line.count == 3, ["GET", "HEAD"].contains(line[0]) else { end(); return }
        let short = line[0] == "HEAD", found = answer(String(line[1]))
        work = Task { [weak self] in
            await self?.reply(found, short: short)
            guard let self, !Task.isCancelled else { return }
            self.work = nil
            self.next()
        }
    }

    private func reply(_ found: Answer?, short: Bool) async {
        switch found {
        case nil: await send(Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8))
        case .text(let text):
            let body = Data(text.utf8)
            await send(Data("HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + (short ? Data() : body))
        case .film(let stream):
            await send(Data("HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nCache-Control: no-store\r\nTransfer-Encoding: chunked\r\n\r\n".utf8))
            if short { return }
            do {
                for try await part in stream where !part.isEmpty { await send(Data((String(part.count, radix: 16) + "\r\n").utf8) + part + Data("\r\n".utf8)) }
                if Task.isCancelled { return }
                await send(Data("0\r\n\r\n".utf8))
            } catch { if !Task.isCancelled { end() } }
        }
    }

    private func send(_ data: Data) async {
        await withCheckedContinuation { done in connection.send(content: data, completion: .contentProcessed { _ in done.resume() }) }
    }
}

@MainActor @Observable
final class Film {
    let file: MacFile
    private(set) var player = AVPlayer()
    private(set) var problem = ""
    @ObservationIgnored private let files: MacFiles
    @ObservationIgnored private var older: Streamed?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var tries = 0

    init(_ file: MacFile, from files: MacFiles) {
        (self.file, self.files) = (file, files)
        player.allowsExternalPlayback = false
        work = Task { [weak self] in await self?.play() }
    }

    private func item(_ url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        (item.startsOnFirstEligibleVariant, item.preferredMaximumResolution, item.preferredPeakBitRate) = (true, CGSize(width: 4096, height: 4096), files.server.rate * 0.85)
        return item
    }

    private func play() async {
        do {
            let url = try await files.server.address(file)
            if Task.isCancelled { return }
            player.replaceCurrentItem(with: item(url))
            player.play()
        } catch let e as MacFiles.Problem where !e.lost {
            if Task.isCancelled { return }
            let old = Streamed(file, from: files)
            (older, player) = (old, old.player)
            player.play()
            return
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
            return
        }
        await startSoon()
        var stuck = 0
        while !Task.isCancelled {
            for _ in 0..<5 where !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)); hurry() }
            guard !Task.isCancelled, let item = player.currentItem else { return }
            let most = files.server.rate * 0.85
            if abs(most - item.preferredPeakBitRate) > item.preferredPeakBitRate * 0.15 { item.preferredPeakBitRate = most }
            let waits = player.timeControlStatus == .waitingToPlayAtSpecifiedRate && !files.server.busy && files.on
            stuck = waits ? stuck + 1 : 0
            let now = item.accessLog()?.events.last?.indicatedBitrate ?? 0, best = files.server.best(file)
            item.preferredForwardBufferDuration = now > 0 && now >= best * 0.95 ? 60 : 9
            if player.timeControlStatus == .playing { tries = 0 }
            guard item.status == .failed || stuck > 10 else { continue }
            stuck = 0
            guard files.on else { continue }
            tries += 1
            guard tries < 5 else { problem = "That film couldn’t be played."; return }
            let at = player.currentTime()
            try? await files.server.restart()
            guard let url = try? await files.server.address(file), !Task.isCancelled else { continue }
            let new = self.item(url)
            player.replaceCurrentItem(with: new)
            if at.isNumeric, at.seconds > 0 { await player.seek(to: at) }
            player.play()
        }
    }

    private func hurry() {
        guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate, let item = player.currentItem, item.status == .readyToPlay else { return }
        let at = item.currentTime(), here = item.loadedTimeRanges.map(\.timeRangeValue).first { $0.containsTime(at) || abs($0.start.seconds - at.seconds) < 0.1 }
        let ahead = here.map { $0.end.seconds - at.seconds } ?? 0, needs = item.accessLog()?.events.last?.indicatedBitrate ?? 0
        if ahead > 6 || ahead > 1.5 && files.server.rate * 0.85 >= needs { player.playImmediately(atRate: 1) }
    }

    private func startSoon() async {
        for _ in 0..<1500 where !Task.isCancelled {
            guard let item = player.currentItem, item.status != .failed else { return }
            hurry()
            if item.status == .readyToPlay, player.timeControlStatus != .waitingToPlayAtSpecifiedRate { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func stop() {
        work?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let older { older.stop() } else { files.server.leave(file) }
    }
}

struct FilmScreen: UIViewControllerRepresentable {
    let player: AVPlayer?
    let poster: UIImage?
    var below: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController(), picture = context.coordinator.picture
        c.view.backgroundColor = .black
        c.allowsPictureInPicturePlayback = false
        c.showsPlaybackControls = false
        (picture.contentMode, picture.frame, picture.autoresizingMask) = (.scaleAspectFit, c.contentOverlayView?.bounds ?? .zero, [.flexibleWidth, .flexibleHeight])
        c.contentOverlayView?.addSubview(picture)
        context.coordinator.watching = c.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak picture] c, _ in
            MainActor.assumeIsolated { UIView.animate(withDuration: c.isReadyForDisplay ? 0.2 : 0) { picture?.alpha = c.isReadyForDisplay ? 0 : 1 } }
        }
        return c
    }

    func updateUIViewController(_ c: AVPlayerViewController, context: Context) {
        context.coordinator.picture.image = poster
        if c.additionalSafeAreaInsets.bottom != below { c.additionalSafeAreaInsets.bottom = below }
        if c.player !== player { c.player = player; c.showsPlaybackControls = player != nil }
    }

    static func dismantleUIViewController(_ c: AVPlayerViewController, coordinator: Coordinator) { coordinator.watching = nil; c.player = nil }

    final class Coordinator { let picture = UIImageView(); var watching: NSKeyValueObservation? }
}

@MainActor
final class Ahead {
    private let files: MacFiles
    private var going: [String: (whole: Bool, work: Task<Void, Never>)] = [:]

    init(files: MacFiles) { self.files = files }

    func look(at id: String, in items: [MacFile]) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let near = [i + 1, i - 1, i + 2].filter(items.indices.contains).map { items[$0] }, keep = Set(near.map(\.id))
        for (old, one) in going where !keep.contains(old) { one.work.cancel(); going[old] = nil }
        for f in near {
            let whole = abs((items.firstIndex(of: f) ?? i) - i) < 2 || f.kind == .picture && !files.isSlow
            guard going[f.id].map({ whole && !$0.whole }) ?? true else { continue }
            going[f.id] = (whole, Task { [files] in
                if f.shows { _ = try? await files.picture(f, size: 360, rank: 1) }
                guard whole else { return }
                if f.kind == .picture { _ = try? await files.picture(f, size: files.sharp, rank: 2) } else { await files.server.warm(f) }
            })
        }
    }

    func stop() { going.values.forEach { $0.work.cancel() }; going = [:] }
}
