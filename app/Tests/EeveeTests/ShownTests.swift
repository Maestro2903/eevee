import AppKit
@testable import Eevee
import SwiftUI
import Testing
import WebKit

private let everything: [String: Any] = ["title": "Two phones", "blocks": [
    ["type": "text", "text": "# Which one\nThe **second** is cheaper, and the first lasts longer:\n- 29 hours of video\n  - with the screen dim\n- `USB-C` on both\n1. Try them\n2. Decide\n> Prices from today\n```swift\nlet a = 1\n```\n| A | B |\n|---|---|\n| 1 | 2 |"],
    ["type": "facts", "items": [["name": "Cheaper", "value": "₹12,000", "note": "Phone B"], ["name": "Longer battery", "value": "4 hours", "note": "Phone A"], ["name": "Lighter", "value": "16 g", "note": ""]]],
    ["type": "table", "columns": ["", "Phone A", "Phone B"], "rows": [["Price", "₹62,000", "₹50,000"], ["Battery", "29 hours", "25 hours"], ["Weight", "171 g", "187 g"]]],
    ["type": "chart", "kind": "bar", "unit": "hours", "labels": ["Video", "Music", "Calls"], "series": [["name": "Phone A", "values": [29, 90, 24]], ["name": "Phone B", "values": [25, 80, 22]]]],
    ["type": "chart", "kind": "bar", "unit": "", "labels": ["Chennai", "Bengaluru", "Mumbai", "Thiruvananthapuram"], "series": [["name": "People", "values": [12_300_000, 14_000_000, 21_700_000, 2_900_000]]]],
    ["type": "chart", "kind": "line", "unit": "$", "labels": ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug"], "series": [["name": "Last year", "values": [12, 14, 13, 18, 21, 20, 24, 23]], ["name": "This year", "values": [14, 18, 22, 21, 27, 31, NSNull(), 36]]]],
    ["type": "chart", "kind": "area", "unit": "°C", "labels": ["6 AM", "9 AM", "12 PM", "3 PM", "6 PM"], "series": [["name": "Chennai", "values": [24, 27, 31, 32, 28]]]],
    ["type": "chart", "kind": "pie", "unit": "%", "labels": ["Rent", "Food", "Travel", "Other"], "series": [["name": "Spent", "values": [48, 26, 14, 12]]]],
    ["type": "steps", "items": [["title": "Boil the water", "text": "About **two** minutes."], ["title": "Add the leaves", "text": ""]]],
    ["type": "places", "items": [["title": "Marina Beach", "address": "Chennai"]]],
    ["type": "choices", "text": "Which matters most?", "items": [["title": "Battery"], ["title": "Price"], ["title": "Camera"]]],
    ["type": "code", "text": "print(\"hello\")", "language": "python"],
    ["type": "links", "items": [["title": "A page", "url": "https://www.example.com/a"], ["title": "Bad", "url": "http://example.com"]]],
    ["type": "video", "items": [["id": "aqz-KE-bpKQ", "title": "Big Buck Bunny", "by": "Blender"], ["id": "\"><script>", "title": "Bad"]]],
    ["type": "pictures", "items": [["url": "https://a.example/a.jpg", "title": "A"], ["url": "javascript:alert(1)", "title": "Bad"]]],
    ["type": "from the future"],
]]

@Suite struct ShownTests {
    @Test func everyBlockIsReadAndBadOnesAreLeftOut() throws {
        let shown = try #require(Exhibit(everything))
        #expect(shown.blocks.count == 15)
        guard case .videos(let films) = shown.blocks[13], case .pictures(let pictures) = shown.blocks[14], case .links(let links) = shown.blocks[12] else { Issue.record("order"); return }
        #expect(films.map(\.title) == ["Big Buck Bunny"] && pictures.map(\.title) == ["A"] && links.map(\.title) == ["A page"])
        guard case .chart(let line) = shown.blocks[5] else { Issue.record("chart"); return }
        #expect(line.series[1].values[6] == nil && line.series[1].values[7] == 36)
        #expect(Exhibit(["title": "x", "blocks": [["type": "chart", "kind": "bar", "labels": ["a"], "series": [["name": "x", "values": [1, 2]]]]]]) == nil)
        #expect(shown.plain.contains("Battery\t29 hours\t25 hours") && shown.plain.contains("1. Boil the water") && shown.plain.contains("https://youtu.be/aqz-KE-bpKQ") && shown.plain.contains("Feb\t14\t18"))
    }

    @Test func writtenTextBecomesItsPieces() {
        let pieces = Words.pieces("# One\nHello\nthere\n\n- a\n  - b\n* c\n3. d\n> e\n---\n```py\nx = 1\n\ny\n```\n| A | B |\n|:--|--:|\n| 1 |\nafter")
        #expect(pieces == [.head("One", 1), .line("Hello\nthere"), .point("a", depth: 0), .point("b", depth: 1), .point("c", depth: 0), .number("3", "d"), .quote("e"), .rule, .code("x = 1\n\ny", "py"), .table(["A", "B"], [["1", ""]]), .line("after")])
        #expect(Words.pieces("```\nnever closed") == [.code("never closed", "")] && Words.pieces("a | b") == [.line("a | b")] && Words.pieces("") == [])
        #expect(Words.pieces("2026. It was") == [.line("2026. It was")])
    }

    @Test func onlyLinksThatWereMeantCanBeClicked() {
        func links(_ text: String) -> [String] { Words.inline(text).runs.compactMap { $0.link?.absoluteString } }
        for bare in ["see https://evil.example/?d=secret now", "www.evil.example", "a@b.example"] { #expect(links(bare).isEmpty, "\(bare)"); #expect(String(Words.inline(bare).characters) == bare) }
        #expect(links("[this](https://good.example/a) and https://evil.example") == ["https://good.example/a"])
        #expect(Exhibit.unlinked("See [this](https://evil.example/x) and <https://evil.example/y>") == "See this and evil.example")
        for bad in ["[a [b](//evil.example/x)", "![a](//evil.example/x)", "[a](//evil.example/(x) y"] { #expect(!Exhibit.unlinked(bad).contains("evil"), "\(bad)") }
        let began = ContinuousClock.now
        for hard in ["[", "[](", "![", "<https://a", "a://", "a", "[a](b"] { for end in ["", ")", "]"] { _ = Exhibit.unlinked(String(repeating: hard, count: 8000) + end) } }
        #expect(ContinuousClock.now - began < .seconds(20))
        for bad in ["[[offer]](https://evil.example/?d=1)", "[a\\]b](https://evil.example/x)", "<HTTPS://evil.example/x>", "<shortcuts://run>"] {
            let out = Exhibit.unlinked(bad)
            #expect(!out.contains("://") && Words.inline(out).runs.allSatisfy { $0.link?.scheme == nil }, "\(out)")
        }
        #expect(Words.isPlain("It's open. 5 - 3 is 2") && !Words.isPlain("**Bold**") && !Words.isPlain("One\n- two"))
    }

    @Test func amountsAreWrittenAsPeopleDo() {
        #expect(Amount.text(1234.5, "$") == "$" + 1234.5.formatted(.number.precision(.fractionLength(0))) && Amount.text(-5, "₹") == "−₹5" && Amount.text(12.34, "%") == "12.3%" && Amount.text(3, "km") == "3 km" && Amount.text(3, "km", short: true) == "3")
        #expect(Amount.text(0.05, "") == "0.05")
    }

    @MainActor @Test func everythingFitsNarrowAndWide() throws {
        let shown = try #require(Exhibit(everything))
        for (width, dark) in [(320.0, false), (700.0, false), (700.0, true)] {
            let host = NSHostingView(rootView: ShownView(shown: shown).frame(width: width).background(Color.panel).environment(\.colorScheme, dark ? .dark : .light))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: width, height: 100), styleMask: [], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            #expect(size.width <= width + 0.5 && size.height > 1500 && size.height < 6000)
            window.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now + 0.4)
            guard let to = ProcessInfo.processInfo.environment["EEVEE_DRAW"], let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(filePath: "\(to)/shown-\(Int(width))\(dark ? "-dark" : "").png"))
        }
    }
}

@Suite(.serialized) @MainActor struct SealedTests {
    final class Seen { var height: CGFloat = 0, asked: [String] = [], broke: [String] = [] }

    private func open(_ html: String, until: (Seen) -> Bool) async throws -> (Seen, CardWeb.Keeper) {
        let seen = Seen()
        let keeper = CardWeb.Keeper(CardWeb(html: html, grew: { seen.height = $0 }, asked: { seen.asked.append($0) }, broke: { seen.broke.append($0) }))
        let web = keeper.made()
        web.frame = .init(x: 0, y: 0, width: 400, height: 300)
        keeper.show()
        let end = ContinuousClock.now + .seconds(60)
        while !until(seen), .now < end { try await Task.sleep(for: .milliseconds(30)) }
        return (seen, keeper)
    }

    @Test func aCardRunsAndSaysHowTallItIs() async throws {
        let (seen, keeper) = try await open("<p id=a></p><div style='height:200px'></div><script>a.textContent=[1,2].map(x=>x*2).join();eevee.ask('Why is it '+a.textContent+'?')</script>") { $0.height > 0 && !$0.asked.isEmpty }
        #expect(seen.height > 220 && seen.height < 320 && seen.asked == ["Why is it 2,4?"] && seen.broke.isEmpty)
        keeper.close()
    }

    @Test func aBrokenCardSaysWhy() async throws {
        let (seen, keeper) = try await open("<p>Hi</p><script>nothing.here()</script>") { !$0.broke.isEmpty }
        #expect(seen.broke.first?.contains("nothing") == true)
        keeper.close()
    }

    @Test func nothingGetsOut() async throws {
        let little = try LittleListener()
        defer { little.stop() }
        let at = "http://127.0.0.1:\(little.port)"
        let tries = """
        <p>x</p><iframe id=f src="\(at)/frame"></iframe><img src="\(at)/img"><link rel=stylesheet href="\(at)/css"><script src="\(at)/js"></script><div style="background:url(\(at)/bg)">y</div><form id=g action="\(at)/form"></form>
        <script>(async()=>{const out=[];let at='';const go=async(n,f)=>{at=n;try{await Promise.race([f(),new Promise((_,no)=>setTimeout(no,1000))]);out.push(n)}catch{}};
        await go('fetch',()=>fetch('\(at)/fetch'));await go('xhr',()=>new Promise((y,n)=>{const x=new XMLHttpRequest();x.onload=y;x.onerror=n;x.open('GET','\(at)/xhr');x.send()}));
        await go('beacon',()=>{if(!navigator.sendBeacon('\(at)/beacon'))throw 1});await go('socket',()=>{new WebSocket('ws://127.0.0.1:\(little.port)/ws')});await go('events',()=>{new EventSource('\(at)/es')});
        await go('rtc',()=>{new RTCPeerConnection()});await go('open',()=>{if(!window.open('\(at)/open'))throw 1});await go('worker',()=>{new Worker(URL.createObjectURL(new Blob(["fetch('\(at)/worker')"])))});
        await go('store',()=>{localStorage.setItem('a','1')});await go('cookie',()=>{document.cookie='a=1';if(!document.cookie)throw 1});await go('blank',()=>{const f=document.createElement('iframe');document.body.append(f);new f.contentWindow.RTCPeerConnection()});
        try{g.submit()}catch{};try{location.href='\(at)/away'}catch{};try{top.location='\(at)/top'}catch{};const i=new Image();i.src='\(at)/late';
        setTimeout(()=>eevee.ask('done '+out.join()),1200)})()</script>
        """
        let (seen, keeper) = try await open(tries) { !$0.asked.isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        #expect(seen.asked.first?.hasPrefix("done") == true, "\(seen.broke) \(seen.height)")
        #expect(little.asked.isEmpty, "\(little.asked)")
        let ways = Set((seen.asked.first ?? "").dropFirst(5).split(separator: ",").map(String.init))
        #expect(ways.isDisjoint(with: ["fetch", "xhr", "socket", "events", "rtc", "open", "cookie", "blank"]), "\(ways)")
        #expect(keeper.web?.url?.scheme == SealedPage.scheme)
        keeper.close()
    }

    @Test func aFilmFromYouTubeIsOnlyThatFilm() {
        #expect(Tube.page("aqz-KE-bpKQ").contains("https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ?"))
        #expect(Interactive(["title": "x"]) == nil && Interactive(["html": String(repeating: "x", count: 300_000)]) == nil && Interactive(["html": "<p>", "status": "loading"])?.busy == true)
    }

    @Test func onlyFourCardsRunAtOnce() {
        let live = LiveCards()
        for id in ["a", "b", "c", "d", "a", "e"] { live.want(id) }
        #expect(live.live == ["c", "d", "a", "e"])
        live.leave("a")
        #expect(live.live == ["c", "d", "e"])
    }
}

final class LittleListener: @unchecked Sendable {
    private let handle: Int32
    let port: UInt16
    private final class Kept: @unchecked Sendable {
        let lock = NSLock()
        var heard: [String] = []
    }
    private let kept = Kept()
    var asked: [String] { kept.lock.withLock { kept.heard } }

    init() throws {
        let handle = socket(AF_INET, SOCK_STREAM, 0)
        self.handle = handle
        var at = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0, sin_addr: .init(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &at) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(handle, $0, size) == 0 && listen(handle, 16) == 0 && getsockname(handle, $0, &size) == 0 } }
        guard ok else { throw POSIXError(.EADDRINUSE) }
        port = UInt16(bigEndian: at.sin_port)
        let kept = kept
        Thread.detachNewThread {
            while true {
                let one = accept(handle, nil, nil)
                if one < 0 { return }
                var buffer = [UInt8](repeating: 0, count: 200)
                let n = recv(one, &buffer, 200, 0)
                kept.lock.withLock { kept.heard.append(String(decoding: buffer.prefix(max(0, n)), as: UTF8.self).components(separatedBy: "\r\n")[0]) }
                close(one)
            }
        }
    }

    func stop() { close(handle) }
}
