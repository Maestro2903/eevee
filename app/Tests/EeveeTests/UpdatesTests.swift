import CryptoKit
import Foundation
import Testing
@testable import Eevee

final class Shelf: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var files: [String: Data] = [:]
    static let lock = NSLock()
    static var session: URLSession { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [Shelf.self]; return URLSession(configuration: c) }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let data = Self.lock.withLock { Self.files[request.url!.absoluteString] }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: data == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if let data { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) @MainActor struct UpdatesTests {
    static let latest = "https://api.github.com/repos/Maestro2903/eevee/releases/latest"

    private func run(_ tool: String, _ arguments: String...) throws {
        let p = Process()
        (p.executableURL, p.arguments, p.standardError) = (URL(filePath: tool), arguments, FileHandle.nullDevice)
        try p.run(); p.waitUntilExit()
        try #require(p.terminationStatus == 0)
    }

    private func made(_ version: String, in room: URL, id: String = "com.eevee.app") throws -> URL {
        let app = room.appending(path: "Eevee.app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: app.path + "/Contents/MacOS/Eevee")
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleExecutable": "Eevee", "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": "26.0"]
        try info.write(to: app.appending(path: "Contents/Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }

    private func room() throws -> URL { let r = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: r, withIntermediateDirectories: true); return r }

    private func said(_ version: String, _ zip: Data, _ more: [String: Any] = [:]) -> [String: Any] {
        let sha = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined(), name = "Eevee-\(version)-arm64.zip"
        return ["tag_name": "v\(version)", "assets": [["name": name, "digest": "sha256:" + sha, "browser_download_url": "\(Release.place)v\(version)/\(name)"]]].merging(more) { $1 }
    }

    private func version(_ app: URL) -> String? { NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }

    @Test func knowsWhichIsNewer() {
        #expect(Release.newer("0.20.0", than: "0.19.0") && Release.newer("0.19.10", than: "0.19.9") && Release.newer("1.0", than: "0.99.9"))
        #expect(!Release.newer("0.19.0", than: "0.19.0") && !Release.newer("0.9.0", than: "0.19.0") && !Release.newer("0.19", than: "0.19.0"))
    }

    @Test func onlyTakesARealRelease() {
        let good = said("0.20.0", Data("a".utf8))
        #expect(Release(good)?.version == "0.20.0")
        #expect(Release(good.merging(["draft": true]) { $1 }) == nil && Release(good.merging(["prerelease": true]) { $1 }) == nil && Release(good.merging(["tag_name": "v0.20.0; rm"]) { $1 }) == nil)
        var file = (good["assets"] as! [[String: Any]])[0]
        file["browser_download_url"] = "https://example.com/Eevee-0.20.0-arm64.zip"
        #expect(Release(good.merging(["assets": [file]]) { $1 }) == nil)
        file = (good["assets"] as! [[String: Any]])[0]
        file["digest"] = nil
        #expect(Release(good.merging(["assets": [file]]) { $1 }) == nil)
    }

    @Test func putsANewVersionInPlaceAndNothingElse() async throws {
        let home = try room(), old = try made("0.19.0", in: home), rule = "identifier \"com.eevee.app\""
        func offer(_ version: String, inside: String? = nil, id: String = "com.eevee.app", spoil: Bool = false, change: Bool = false) throws {
            let r = try room(), app = try made(inside ?? version, in: r, id: id), zip = r.appending(path: "a.zip")
            if change { try Data("more".utf8).write(to: app.appending(path: "Contents/MacOS/Eevee")) }
            try run("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, zip.path)
            let data = try Data(contentsOf: zip), info = try JSONSerialization.data(withJSONObject: said(version, data))
            Shelf.lock.withLock { Shelf.files = [Self.latest: info, "\(Release.place)v\(version)/Eevee-\(version)-arm64.zip": spoil ? data + [0] : data] }
        }
        func tried(rule: String? = rule) async -> (closed: Bool, state: Updates.State) {
            let u = Updates(app: old, version: "0.19.0", rule: rule, session: Shelf.session)
            await u.check()
            var closed = false
            if case .found(let r) = u.state { do { try await u.replace(with: r); closed = true } catch { return (false, .failed(error.localizedDescription)) } }
            return (closed, u.state)
        }
        for (why, make) in [("damaged", { try offer("0.20.0", spoil: true) }), ("changed after signing", { try offer("0.20.0", change: true) }), ("another app", { try offer("0.20.0", id: "com.other.app") }), ("another version inside", { try offer("0.20.0", inside: "0.18.0") })] as [(String, () throws -> Void)] {
            try make()
            let r = await tried()
            #expect(!r.closed && version(old) == "0.19.0", "\(why)")
            guard case .failed = r.state else { Issue.record("\(why): \(r.state)"); continue }
        }
        try offer("0.19.0")
        #expect(await tried().state == .newest)
        try offer("0.20.0")
        #expect(await tried(rule: nil).closed == false && version(old) == "0.19.0")
        #expect(await tried().closed && version(old) == "0.20.0")
        Shelf.lock.withLock { Shelf.files = [:] }
        guard case .failed = await tried().state else { Issue.record("no GitHub"); return }
        try FileManager.default.removeItem(at: home)
    }
}
