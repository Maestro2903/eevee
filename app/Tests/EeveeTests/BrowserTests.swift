import Foundation
import Testing
import WebKit
@testable import Eevee

@Suite(.serialized) @MainActor struct BrowserTests {
    @Test func opensOnlyPublicPages() {
        for ok in ["https://example.com/a?b=1", "http://news.example.co.in", "https://8.8.8.8/"] { #expect(Browser.openable(URL(string: ok)!), "\(ok)") }
        for bad in ["file:///etc/passwd", "http://localhost:3000", "http://127.0.0.1", "http://192.168.1.1/admin", "http://10.0.0.2", "http://[::1]/", "http://172.20.1.1", "http://169.254.169.254/latest", "http://printer.local", "http://router", "javascript:alert(1)", "https://user@example.com",
                    "http://2130706433/", "http://0x7f.0.0.1/", "http://127.1/", "data:text/html,x"] { #expect(!Browser.openable(URL(string: bad)!), "\(bad)") }
        #expect(Browser.search("a & b").absoluteString == "https://duckduckgo.com/?q=a%20%26%20b")
    }

    @Test func knowsWhatIsInsideAHome() async {
        for bad in ["http://localhost.:3000", "http://printer.local./", "https://router.lan.", "https://fritz.box", "https://a.routerlogin.net", "https://nas.localdomain", "https://127.0.0.1.nip.io", "https://localtest.me", "https://1.2.3", "https://100.100.1.1"] { #expect(!Browser.openable(URL(string: bad)!), "\(bad)") }
        for ok in ["https://notlocal.com", "https://homes.com", "https://lan.example.com", "https://10.example.com"] { #expect(Browser.openable(URL(string: ok)!), "\(ok)") }
        #expect(Browser.inside([0x20, 0x02, 192, 168, 0, 1] + [UInt8](repeating: 0, count: 10)) && !Browser.inside([0x20, 0x02, 93, 184, 215, 14] + [UInt8](repeating: 0, count: 10)))
        #expect(Browser.inside([192, 168, 0, 1]) && Browser.inside([100, 64, 0, 1]) && !Browser.inside([1, 1, 1, 1]) && Browser.inside([1, 2]))
        var six = [UInt8](repeating: 0, count: 16); six[15] = 1
        #expect(Browser.inside(six))
        six = [UInt8](repeating: 0, count: 10) + [0xff, 0xff, 10, 0, 0, 1]
        #expect(Browser.inside(six) && Browser.inside([0xfd] + [UInt8](repeating: 1, count: 15)) && !Browser.inside([0x26, 0x06] + [UInt8](repeating: 1, count: 14)))
        #expect(await Browser.leadsInside("localhost"))
        let list = try? JSONSerialization.jsonObject(with: Data(Browser.rules.utf8)) as? [[String: Any]]
        #expect((list?.count ?? 0) > 40)
        #expect(await withCheckedContinuation { c in WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "test", encodedContentRuleList: Browser.rules) { made, e in c.resume(returning: made != nil && e == nil) } })
        let patterns = (list ?? []).compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
        func blocks(_ url: String) -> Bool { patterns.contains { url.range(of: $0, options: .regularExpression) != nil } }
        for bad in ["http://192.168.1.1/x", "https://10.0.0.1:8443/", "http://127.0.0.1/", "http://172.20.0.1/", "http://[::1]/", "http://router/", "http://nas.local/", "http://nas.local./", "http://100.100.100.1/", "http://fritz.box/"] { #expect(blocks(bad), "\(bad)") }
        for ok in ["https://example.com/192.168.1.1/", "https://10.example.com/", "https://172.217.0.1/", "https://local.example.com/", "https://1.1.1.1/"] { #expect(!blocks(ok), "\(ok)") }
    }

    @Test func readsWhatIsPutInASlotAndNamesIconButtons() async {
        let it = await load("<my-card><h2 slot=head>The title</h2><a href='/more'>Read more</a></my-card><button aria-label='Save this'>\u{E866}</button><button><svg><title>Zoom in</title></svg></button><ul><li></ul><script>customElements.define('my-card', class extends HTMLElement { constructor() { super(); this.attachShadow({ mode: 'open' }).innerHTML = '<slot name=head></slot><slot></slot>'; } })</script>")
        let text = (await it.act(["do": "read"], checks: false)["page"] as? [String: Any])?["text"] as? String ?? ""
        for wanted in ["# The title", "link: Read more]", "button: Save this]", "button: Zoom in]"] { #expect(text.contains(wanted), "\(text)") }
        #expect(!text.contains("\u{E866}") && !text.split(separator: "\n").contains("-"))
    }

    @Test func judgesTheNameThatIsShown() async {
        for html in ["<button data-tooltip='Delete forever'><span style='display:none'>More</span><i></i></button>", "<button>\(String(repeating: "<svg><title></title></svg>", count: 13))<i aria-label='Delete forever'></i></button>"] {
            let it = await load(html)
            _ = await it.act(["do": "read"], checks: false)
            #expect(await it.act(["do": "click", "n": 0], checks: false)["confirm"] != nil, "\(html)")
        }
    }

    private func load(_ html: String) async -> Browser {
        let it = Browser()
        it.lay(html + "<p>ready</p>")
        for _ in 0..<160 {
            if ((await it.act(["do": "read"], checks: false)["page"] as? [String: Any])?["text"] as? String ?? "").contains("ready") { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return it
    }

    @Test func asksBeforeAPageSendsOrBuys() async {
        let sent = "onsubmit=\"document.title='SENT';return false\""
        let asks: [(String, [String: Any])] = [
            ("<form \(sent)><input placeholder='Write a comment'></form>", ["do": "fill", "n": 0, "text": "hi", "enter": true]),
            ("<form \(sent)><button>Reply</button></form>", ["do": "click", "n": 0]),
            ("<form \(sent)><button>Carry on</button></form>", ["do": "click", "n": 0]),
            ("<form method=get \(sent)><button formmethod=post formaction=/order>Continue</button></form>", ["do": "click", "n": 0]),
            ("<form method=post \(sent)><button role=tab>Continue now</button></form>", ["do": "click", "n": 0]),
            ("<form method=post \(sent)><a href='#' onclick=\"this.closest('form').requestSubmit()\">Go on</a></form>", ["do": "click", "n": 0]),
            ("<form method=post \(sent)><input aria-label='Message about your research'></form>", ["do": "fill", "n": 0, "text": "hi", "enter": true]),
            ("<form method=post \(sent)><input type=search name=q></form>", ["do": "fill", "n": 0, "text": "hi", "enter": true]),
            ("<button aria-label='See details' onclick=\"document.title='SENT'\">Buy now for $499</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\">\(String(repeating: "Lovely lamp for your desk. ", count: 8)) Buy now</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\">Jetzt kaufen</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\">Comprar ahora</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\">Zxqv brmpf</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\"><img alt='Place bid'></button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\">Deactivate account</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\">Yes, continue</button>", ["do": "click", "n": 0]),
            ("<a href='/checkout/pay'>Continue</a>", ["do": "click", "n": 0]),
            ("<a href='/account/delete?confirm=1'>Yes</a>", ["do": "click", "n": 0]),
            ("<a href='/x'>Place bid</a>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\">Follow</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='SENT'\"></button>", ["do": "click", "n": 0]),
        ]
        for (html, what) in asks {
            let r = await (await load(html)).act(what, checks: false)
            #expect(r["confirm"] != nil, "went through: \(html.prefix(150)) \(r)")
        }

        for (html, asks) in [("<a href='/order/confirm?id=1'>Buy now and pay with your saved card today please</a>", true), ("<a href='/x/delete'>Everything about your account and all of its data here</a>", true), ("<a href='/news/apple-to-buy-beats'>Apple says it will buy a company that makes headphones</a>", false),
                             ("<a href='/p'>Publications</a>", false), ("<a href='/p'>Exclusive offers</a>", false), ("<a href='/p'>Reservations</a>", false), ("<a href='/p'>Taxpayer information</a>", false), ("<a href='/p'>Delete account</a>", true), ("<a href='/account/close'>Please click here to delete your account for ever</a>", true), ("<a href='/p'>Jetzt kaufen</a>", true), ("<a href='#'>Reply</a>", true), ("<a href='javascript:void 0'>Post comment</a>", true), ("<a href='#history'>3.1 Etymology</a>", false)] {
            let it = await load(html)
            let r = await it.act(["do": "click", "n": 0], checks: false)
            #expect((r["confirm"] != nil) == asks, "\(html) \(r)")
        }
        #expect(await (await load("<form><input type=password><button type=button onclick=\"this.form.requestSubmit()\">Continue</button></form>")).act(["do": "click", "n": 1], checks: false)["problem"] != nil)
        let chat = await load("<div role=textbox contenteditable aria-label=Message onkeydown=\"if (event.key == 'Enter') document.title = 'SENT'\"></div>")
        #expect(await chat.act(["do": "fill", "n": 0, "text": "hi", "enter": true], checks: false)["confirm"] != nil)
        #expect((await chat.act(["do": "fill", "n": 0, "text": "hi", "enter": true, "was": "Return in “Message”"], checks: false)["page"] as? [String: Any])?["title"] as? String == "SENT")
        let grows = await load("<input placeholder=Name><button onclick=\"document.body.prepend(Object.assign(document.createElement('input'), { placeholder: 'New' }))\">Show more</button>")
        _ = await grows.act(["do": "read"], checks: false)
        let page = (await grows.act(["do": "click", "n": 1], checks: false)["page"] as? [String: Any])?["text"] as? String ?? ""
        #expect(page.contains("[0 box: Name]") && page.contains("[2 box: New]"), "\(page)")
        let label = await (await load("<button aria-label='See details'>Buy now for $499</button>")).act(["do": "click", "n": 0], checks: false)["confirm"] as? String
        #expect(label == "Buy now for $499")
        let goes: [(String, [String: Any])] = [
            ("<form action=/s onsubmit=\"document.title='ok';return false\"><input name=q><button>Go</button></form>", ["do": "fill", "n": 0, "text": "lamp", "enter": true]),
            ("<form role=search onsubmit=\"document.title='ok';return false\"><input name=x><button>Search</button></form>", ["do": "click", "n": 1]),
            ("<button onclick=\"document.title='ok'\">Show more</button>", ["do": "click", "n": 0]),
            ("<div role=search><form action=/search onsubmit=\"document.title='ok';return false\"><textarea name=q role=combobox aria-label=Search></textarea><button>Google Search</button></form></div>", ["do": "fill", "n": 0, "text": "lamp", "enter": true]),
            ("<div role=search><form action=/search onsubmit=\"document.title='ok';return false\"><textarea name=q role=combobox aria-label=Search></textarea><button>Google Search</button></form></div>", ["do": "click", "n": 1]),
            ("<form onsubmit=\"document.title='ok';return false\"><label>Search <span id=c>0/50</span><input name=q oninput=\"c.textContent='4/50'\"></label></form>", ["do": "fill", "n": 0, "text": "lamp", "enter": true]),
            ("<button onclick=\"document.title='ok'\">Mumbai</button>", ["do": "click", "n": 0]),
            ("<button aria-label='Friday, January 15, 2027' onclick=\"document.title='ok'\">15</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='ok'\">Close</button>", ["do": "click", "n": 0]),
            ("<button onclick=\"document.title='ok'\">2</button>", ["do": "click", "n": 0]),
        ]
        for (html, what) in goes {
            let r = await (await load(html)).act(what, checks: false)
            #expect((r["page"] as? [String: Any])?["title"] as? String == "ok", "\(html.prefix(120)) \(r)")
        }
    }

    @Test func leavesPasswordsCodesAndCardsToTheUser() async {
        for box in ["<input type=password>", "<input placeholder='6-digit code'>", "<label>Card no.<input></label>", "<label>Kartennummer<input></label>", "<label>Kennwort<input></label>", "<label>Expiry date<input></label>", "<label>Expiry month<input></label>", "<label>PIN<input></label>", "<label>Card PIN code<input></label>", "<label>Bank PIN code<input></label>", "<input autocomplete='billing CC-number'>",
                    "<input autocomplete='section-a cc-number'>", "<input inputmode=numeric maxlength=6 aria-label='Enter it'>", "<input name=otpValue>", "<input id=cardNumber>"] {
            let r = await (await load(box)).act(["do": "fill", "n": 0, "text": "1"], checks: false)
            #expect((r["problem"] as? String ?? "").contains("Only the user"), "\(box) \(r)")
        }
        for box in ["<label>Promo code<input></label>", "<label>Postal code<input></label>", "<label>PIN code<input></label>", "<input placeholder='Enter pincode' inputmode=numeric maxlength=6>", "<input aria-label=ZIP inputmode=numeric maxlength=5>", "<input aria-label=Day inputmode=numeric maxlength=2>", "<input aria-label=Guests inputmode=numeric maxlength=2>", "<input type=search aria-label='Search code, repositories, users'>", "<input placeholder='City'>", "<input inputmode=numeric maxlength=3 aria-label=Quantity>"] {
            #expect(await (await load(box)).act(["do": "fill", "n": 0, "text": "1"], checks: false)["page"] != nil, "\(box)")
        }
        let form = await load("<form method=post><input placeholder=Email><input type=password value=made-up-secret></form>")
        #expect(await form.act(["do": "fill", "n": 0, "text": "a@example.com"], checks: false)["page"] != nil)
        #expect((await form.act(["do": "fill", "n": 0, "text": "a@example.com", "enter": true], checks: false)["problem"] as? String ?? "").contains("only the user"))
        let shown = await (await load("<label>Enter the code we sent you<input value=482913></label>")).act(["do": "read"], checks: false)["page"] as? [String: Any]
        let words = shown?["text"] as? String ?? ""
        #expect(words.contains("secret box") && !words.contains("482913"))
    }

    @Test func doesNothingWhenThePageChangesUnderneath() async {
        let it = await load("<button id=b onclick=\"document.title='SENT'\">Buy now</button><script>setTimeout(() => { b.textContent = 'Buy now, twice' }, 1500)</script>")
        #expect(await it.act(["do": "click", "n": 0], checks: false)["confirm"] as? String == "Buy now")
        try? await Task.sleep(for: .seconds(2))
        #expect(await it.act(["do": "click", "n": 0, "was": "Buy now"], checks: false)["confirm"] as? String == "Buy now, twice")
        let same = await load("<form id=f method=post action=/a onsubmit=\"document.title='SENT';return false\"><button>Book it</button></form><script>setTimeout(() => { f.action = '/other' }, 1500)</script>")
        #expect(await same.act(["do": "click", "n": 0], checks: false)["confirm"] as? String == "Book it")
        try? await Task.sleep(for: .seconds(2))
        #expect(await same.act(["do": "click", "n": 0, "was": "Book it"], checks: false)["confirm"] as? String == "Book it")
        #expect((await same.act(["do": "click", "n": 0, "was": "Book it"], checks: false)["page"] as? [String: Any])?["title"] as? String == "SENT")
    }

    @Test func readsWhatIsInsideBigThingsToPress() async {
        let words = String(repeating: "A long and lovely story about this lamp. ", count: 6)
        let r = await (await load("<div onclick='x()'>\(words)<b>Price 499</b><button>Details</button></div>")).act(["do": "read"], checks: false)["page"] as? [String: Any]
        let text = r?["text"] as? String ?? ""
        #expect(text.contains("Price 499") && text.contains("button: Details"))
    }

    @Test func showsOnlyAnAddressThatIsReallyOpen() async throws {
        let it = Browser()
        it.lay("<p>ready</p>")
        for _ in 0..<100 { if it.title == "" , !it.loading { break }; try await Task.sleep(for: .milliseconds(30)) }
        let before = it.address
        it.go("https://192.0.2.1/accounts.google.com/signin")
        for _ in 0..<20 { #expect(it.address == before && !it.address.contains("google")); try await Task.sleep(for: .milliseconds(60)) }
    }

    @Test func readsAndUsesARealPage() async throws {
        let it = Browser()
        it.lay("""
        <h1>Trains</h1><p>Leaves at <b>9:40</b>.</p><div style="display:none">hidden words</div>
        <form method="get" action="/find" onsubmit="document.title='searched '+q.value;return false"><label>Search trains<input name="q"></label></form>
        <form method="post" action="/buy" onsubmit="document.title='sent';return false"><input name="who" placeholder="Your name"><select name="c"><option>First</option><option>Second</option></select>
        <label><input type="checkbox" name="w"> Window seat</label><button>Book it</button></form>
        <form method="post"><input type="password" name="p" value="made-up-secret"><button>Log in</button></form>
        <a href="https://example.com/b" target="_blank">Timetable</a><button onclick="document.title='more';alert('Three left')">Show more</button><button aria-label="Close"></button>
        """)
        func page(_ e: [String: Any]) async throws -> [String: Any] {
            let r = await it.act(e, checks: false)
            return try #require(r["page"] as? [String: Any], "\(r)")
        }
        var text = ""
        for _ in 0..<100 { text = (try? await page(["do": "read"]))?["text"] as? String ?? ""; if text.contains("Timetable") { break }; try await Task.sleep(for: .milliseconds(50)) }
        #expect(text.contains("# Trains") && text.contains("Leaves at 9:40.") && !text.contains("hidden words") && !text.contains("made-up-secret") && text.contains("secret box"))
        func n(_ what: String) throws -> Int { try #require(text.firstMatch(of: try Regex("\\[(\\d+) [a-z ]+: \(what)")).flatMap { Int($0.output[1].substring ?? "") }, "\(what) in \(text)") }
        #expect(try await page(["do": "fill", "n": n("Search trains"), "text": "Chennai", "enter": true])["title"] as? String == "searched Chennai")
        _ = try await page(["do": "choose", "n": n("c"), "text": "second"])
        text = try await page(["do": "click", "n": n("Window seat")])["text"] as? String ?? ""
        #expect(text.contains("\"Second\"") && text.contains("Window seat on"))
        #expect(await it.act(["do": "click", "n": try n("Book it")], checks: false)["confirm"] as? String == "Book it")
        #expect(try await page(["do": "click", "n": n("Book it"), "was": "Book it"])["title"] as? String == "sent")
        #expect(await it.act(["do": "click", "n": try n("Log in")], checks: false)["problem"] != nil)
        #expect(await it.act(["do": "fill", "n": try n("p"), "text": "x"], checks: false)["problem"] != nil)
        let more = try await page(["do": "click", "n": n("Show more")])
        #expect(more["title"] as? String == "more" && more["said"] as? String == "Three left")
        #expect(await it.act(["do": "click", "n": 999], checks: false)["problem"] != nil)
        #expect(await it.act(["do": "go", "url": "http://127.0.0.1/"], checks: false)["problem"] != nil)
    }
}
