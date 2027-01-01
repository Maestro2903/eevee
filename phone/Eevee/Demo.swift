#if DEBUG
import SwiftUI
import UIKit

@MainActor
enum Demo {
    static let on = ProcessInfo.processInfo.environment["EEVEE_DEMO"] != nil
    static let routinesAlone = ProcessInfo.processInfo.environment["EEVEE_ROUTINES"] == "alone"
    private(set) static var asked: [String] = []
    private static var track: [String: Any] = ["title": "Midnight City", "artist": "M83", "album": "Hurry Up", "playing": true, "position": 60.0, "duration": 243.0, "volume": 60.0, "artwork": cover()]
    private static func web(_ step: String, status: String = "working") -> [String: Any] { ["goal": "Find the cheapest flight to Kochi", "site": "flights.example", "step": step, "turn": "", "status": status, "where": "Browserbase", "steps": ["Searching for “Chennai to Kochi”", "Opening flights.example", "Typing in “From”", "Reading the page"]] }
    static let shown: [String: Any] = ["title": "Two phones", "blocks": [
        ["type": "facts", "items": [["name": "Cheaper", "value": "₹12,000", "note": "Phone B"], ["name": "Longer battery", "value": "4 hours", "note": "Phone A"]]],
        ["type": "table", "columns": ["", "Phone A", "Phone B"], "rows": [["Price", "₹62,000", "₹50,000"], ["Battery", "29 hours", "25 hours"], ["Weight", "171 g", "187 g"]]],
        ["type": "chart", "kind": "line", "unit": "%", "labels": ["8 AM", "11 AM", "2 PM", "5 PM", "8 PM", "11 PM"], "series": [["name": "Phone A", "values": [100, 88, 74, 61, 45, 33]], ["name": "Phone B", "values": [100, 83, 65, 49, 30, 14]]]],
        ["type": "choices", "text": "Which matters most?", "items": [["title": "Battery"], ["title": "Price"], ["title": "Camera"]]],
    ]]
    private static var effort = "low"
    private static var first: [String: Any] = ["service": "claude", "model": ""]
    static let companies: [[String: Any]] = [
        ["id": "claude", "name": "Claude", "models": [["id": "claude-opus-5-6", "name": "Claude Opus 5.6", "about": "$4 in, $20 out", "room": 1_000_000], ["id": "claude-sonnet-5-6", "name": "Claude Sonnet 5.6", "about": "$2 in, $10 out", "room": 1_000_000], ["id": "claude-haiku-5-5", "name": "Claude Haiku 5.5", "about": "$0.1 in, $0.5 out", "room": 1_000_000]]],
        ["id": "groq", "name": "Groq", "models": [["id": "openai/gpt-oss-120b", "name": "openai/gpt-oss-120b", "about": "", "room": 131_072]]],
    ]
    static let tips = """
    <div style="display:grid;gap:14px"><label>Bill<br><input id="b" type="number" value="1200"></label><label>Tip <b id="t"></b><input id="p" type="range" min="0" max="30" value="10"></label><label>People<br><input id="n" type="number" value="3" min="1"></label>
    <div><small>Each pays</small><div id="o" style="font-size:32px;font-weight:600"></div></div><button class="main" onclick="eevee.ask('Is ten percent normal in India?')">What’s normal here?</button></div>
    <script>const f=()=>{t.textContent=p.value+"%";const v=b.value*(1+p.value/100)/Math.max(1,n.value);o.textContent="₹"+(isFinite(v)?v:0).toLocaleString(undefined,{maximumFractionDigits:2})};for(const i of [b,p,n])i.oninput=f;f()</script>
    """
    private static let names = ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "names" ? ["What should I cook tonight", "Plan a weekend in Pondicherry", "Compare three laptops", "How far away is the moon?", "Practise for the interview", "Songs for a long drive", "A letter to the landlord", "Rain this week"] : []
    private static var talks: [[String: Any]] = (1...14).map { ["id": $0, "title": names.isEmpty ? "Chat number \($0)" : names[($0 - 1) % names.count], "last": "Answer \($0)", "started": Date.now.timeIntervalSince1970 - Double($0) * 40_000, "pinned": $0 == 2] }

    private static func cover() -> String {
        let size = CGSize(width: 300, height: 300), file = FileManager.default.temporaryDirectory.appending(path: "cover.png")
        let picture = UIGraphicsImageRenderer(size: size).image { c in
            UIColor(red: 0.10, green: 0.20, blue: 0.42, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: size))
            for (i, color) in [UIColor(red: 0.16, green: 0.47, blue: 0.80, alpha: 1), UIColor(red: 0.45, green: 0.75, blue: 0.95, alpha: 1), UIColor(red: 0.97, green: 0.86, blue: 0.93, alpha: 1)].enumerated() {
                color.setFill(); c.cgContext.fillEllipse(in: CGRect(x: 40 + i * 42, y: 150 - i * 44, width: 190 - i * 52, height: 190 - i * 52))
            }
        }
        try? picture.pngData()?.write(to: file)
        return file.absoluteString
    }

    static func begin(_ model: PhoneModel) {
        if ProcessInfo.processInfo.environment["EEVEE_DEMO"]?.hasPrefix("away") == true { Task { try? await Task.sleep(for: .seconds(ProcessInfo.processInfo.environment["EEVEE_LEAVES"].flatMap(Double.init) ?? 2)); model.pretendMacLeft() } }
        model.told(["event": ["type": "talks", "items": talks]])
        model.told(["event": ["type": "now_playing", "track": track]])
        model.told(["event": ["type": "model_now", "service": "claude", "model": "claude-haiku-5-5", "auto": true]])
        model.told(["event": ["type": "room", "used": 14_200]])
        if ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "song" {
            model.told(["event": ["type": "user_text", "text": "Play Midnight City", "final": true]])
            model.told(["event": ["type": "eevee_text", "text": "Playing it on your iPhone."]])
            model.told(["event": ["type": "card", "id": "music", "kind": "music", "data": track]])
        }
        if !["card", "away-card"].contains(ProcessInfo.processInfo.environment["EEVEE_DEMO"]) { return }
        model.told(["event": ["type": "card", "id": "mail", "kind": "approval", "data": ["verb": "send", "fields": ["to": "asha@example.com", "cc": "", "bcc": "", "subject": "Friday", "body": "See you at six.", "attached": "/Users/me/Plan.pdf"], "status": "waiting", "note": ""]]])
    }

    static var widgets: some View {
        let full = Glance(events: [.init(title: "Tea with Asha", start: .now.addingTimeInterval(5400), end: .now.addingTimeInterval(9000), place: "Blue Door Café")], knowsCalendar: true, unread: 3, mailAt: .now, song: .init(title: "Midnight City", artist: "M83"), songAt: .now)
        return VStack(spacing: 18) {
            ForEach([full, Glance(knowsCalendar: true, unread: 0, mailAt: .now), Glance()].indices, id: \.self) { i in
                let one = [full, Glance(knowsCalendar: true, unread: 0, mailAt: .now), Glance()][i]
                HStack(spacing: 12) { Today(glance: one, date: .now, small: true).padding(16).frame(width: 158, height: 158).background(Color.page, in: .rect(cornerRadius: 24, style: .continuous)); Spacer(minLength: 0) }
                Today(glance: one, date: .now).padding(16).frame(width: 338, height: 158).background(Color.page, in: .rect(cornerRadius: 24, style: .continuous))
            }
        }
        .padding(26).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(red: 0.55, green: 0.6, blue: 0.75)).ignoresSafeArea()
    }

    static func speak(to model: PhoneModel) {
        Task {
            var said = ""
            for word in "Remind me to call the bank tomorrow".split(separator: " ") {
                try? await Task.sleep(for: .milliseconds(260))
                said = Written.join(said, String(word))
                model.pretendToHear(said)
            }
        }
    }

    static var routines: [[String: Any]] = []
    static func answer(_ type: String, _ more: [String: Any], _ model: PhoneModel) {
        asked.append(type)
        func inTurn(_ all: [String: Any]...) { Task { try? await Task.sleep(for: .milliseconds(180)); for e in all + [["type": "state", "state": "asleep"]] { model.told(["event": e]) } } }
        func tell(_ e: [String: Any]) { Task { try? await Task.sleep(for: .milliseconds(180)); model.told(["event": e]) } }
        switch type {
        case "routines", "routine_save", "routine_turn", "routine_remove", "routine_run":
            if let new = more["routine"] as? [String: Any] { let id = (new["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString; routines.removeAll { $0["id"] as? String == id }; routines.append(new.merging(["id": id, "said": "Every day at 8:00 AM", "next": Date.now.addingTimeInterval(9000).timeIntervalSince1970]) { $1 }) }
            if let id = more["id"] as? String, let i = routines.firstIndex(where: { $0["id"] as? String == id }) {
                if type == "routine_remove" { routines.remove(at: i) } else if type == "routine_turn" { routines[i]["on"] = more["on"] } else if type == "routine_run" { routines[i]["runs"] = [["at": Date.now.timeIntervalSince1970, "how": "done", "line": "You have tea with Asha at four, and Ravi is waiting for the notes.", "body": "**Today**\n- 4:00 PM, Tea with Asha\n- 6:30 PM, Gym"]] }
            }
            tell(["type": "routines", "items": routines, "saved": more["n"] ?? ""])
        case "routine_draft": tell(["type": "routine_drafted", "routine": ["name": "Week summary", "what": "Sum up my week.", "when": ["kind": "days", "days": [4], "at": "17:00"]]])
        case "routine_talk": tell(["type": "routine_talk", "talk": 1])
        case "models": tell(["type": "models", "companies": Self.companies])
        case "choose_effort": effort = more["effort"] as? String ?? "low"
        case "choose_model":
            let id = more["model"] as? String ?? ""
            tell(["type": "model_now", "service": more["service"] ?? "", "model": id.isEmpty ? "claude-haiku-5-5" : id, "auto": id.isEmpty, "effort": effort, "default": first])
        case "default_model": first = more; tell(["type": "model_now", "service": more["service"] ?? "", "model": more["model"] ?? "", "auto": false, "effort": effort, "default": more])
        case "talk" where more["id"] as? Int == 2:
            tell(["type": "talk", "id": 2, "turns": [["who": "User", "text": "Compare the two phones"], ["who": "Eevee", "text": "The second is cheaper."]], "shown": [["id": "old-1", "after": 1, "kind": "show", "data": Self.shown]]])
        case "talk":
            let id = more["id"] as? Int ?? 0
            tell(["type": "talk", "id": id, "turns": (1...(id == 4 ? 120 : 16)).flatMap { [["who": "User", "text": "Question \($0) of chat \(id)"], ["who": "Eevee", "text": "Answer \($0) of chat \(id). It goes on for a while, so that the chat is longer than the screen."]] }])
        case "text" where (more["text"] as? String ?? "").contains("tunnel") && asked.count(where: { $0 == "text" }) == 1:
            Task { try? await Task.sleep(for: .milliseconds(400)); model.pretendUnsent(); model.told(["event": ["type": "state", "state": "asleep"]]) }
        case "text" where (more["text"] as? String ?? "").contains("credit"):
            guard more["again"] as? Bool != true else { inTurn(["type": "eevee_text", "text": "It works again."]); return }
            inTurn(["type": "user_text", "text": more["text"] ?? "", "final": true, "n": more["n"] ?? ""], ["type": "error", "message": "Your Claude account is out of credit.", "failed": true, "credit": "claude"])
        case "text" where (more["text"] as? String ?? "").contains("ompare"):
            inTurn(["type": "user_text", "text": more["text"] ?? "", "final": true], ["type": "card", "id": "shown", "kind": "show", "data": Self.shown], ["type": "eevee_text", "text": "The second is cheaper. The first lasts four hours longer."])
        case "text" where (more["text"] as? String ?? "").contains("calculator"):
            inTurn(["type": "user_text", "text": more["text"] ?? "", "final": true], ["type": "card", "id": "widget", "kind": "widget", "data": ["title": "Tip calculator", "status": "done", "html": Self.tips]], ["type": "eevee_text", "text": "Move the tip, and it works out the rest."])
        case "text" where (more["text"] as? String ?? "").contains("long"):
            model.told(["voice": "open"])
            tell(["type": "user_text", "text": more["text"] ?? "", "final": true]); tell(["type": "state", "state": "thinking"])
            if (more["text"] as? String ?? "").contains("job") { tell(["type": "card", "id": "job", "kind": "task", "data": ["id": "job", "title": "Compare three laptops", "status": "working", "step": "Reading reviews", "summary": "", "body": ""]])
                Task {
                    for (who, words) in [("eevee_text", "I’ve started on it."), ("user_text", "Thanks"), ("eevee_text", "I’ll say when it’s done."), ("user_text", "And the weather?")] {
                        try? await Task.sleep(for: .milliseconds(350))
                        model.told(["event": ["type": who, "text": words, "final": true]])
                    }
                }
            }
        case "text" where (more["text"] as? String ?? "").contains("flight"):
            tell(["type": "user_text", "text": more["text"] ?? "", "final": true])
            tell(["type": "card", "id": "web", "kind": "web", "data": Self.web("Searching for “Chennai to Kochi”")])
            Task { try? await Task.sleep(for: .seconds(2)); model.told(["event": ["type": "card", "id": "web", "kind": "web", "data": Self.web("Reading the page")]]); model.told(["event": ["type": "state", "state": "asleep"]]) }
        case "browse_look":
            let picture = UIGraphicsImageRenderer(size: CGSize(width: 960, height: 600)).jpegData(withCompressionQuality: 0.5) { c in
                UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 960, height: 600))
                for (n, words) in ["Chennai to Kochi, 9 January", "06:10  IndiGo  ₹3,420", "09:45  Air India  ₹4,180", "18:20  IndiGo  ₹3,960"].enumerated() { (words as NSString).draw(at: CGPoint(x: 60, y: 60 + n * 110), withAttributes: [.font: UIFont.systemFont(ofSize: n == 0 ? 44 : 34, weight: n == 0 ? .bold : .regular), .foregroundColor: UIColor.black]) }
            }
            tell(["type": "browse_seen", "image": picture.base64EncodedString()])
        case "browse_stop": tell(["type": "card", "id": "web", "kind": "web", "data": Self.web("", status: "done")])
        case "voice_open": Task { try? await Task.sleep(for: .milliseconds(180)); model.told(["voice": "open"]) }
        case "interrupt": tell(["type": "state", "state": "listening"])
        case "cancel_job": tell(["type": "card_removed", "id": "job"])
        case "text":
            tell(["type": "user_text", "text": more["text"] ?? "", "final": true])
            Task { try? await Task.sleep(for: .seconds(0.7)); model.told(["event": ["type": "eevee_text", "text": "You said: \(more["text"] ?? "")"]]); model.told(["event": ["type": "state", "state": "asleep"]]) }
        case "delete_talks": talks = []; tell(["type": "talks", "items": talks])
        case "delete_talk": talks.removeAll { $0["id"] as? Int == more["id"] as? Int }; tell(["type": "talks", "items": talks])
        case "pin_talk", "rename_talk":
            for i in talks.indices where talks[i]["id"] as? Int == more["id"] as? Int { if let on = more["on"] { talks[i]["pinned"] = on }; if let name = more["title"] { talks[i]["title"] = name } }
            tell(["type": "talks", "items": talks])
        case "music":
            switch more["action"] as? String {
            case "toggle": track["playing"] = !(track["playing"] as? Bool ?? false)
            case "next": track["title"] = "Wait"
            case "previous": track["title"] = "Outro"
            case "shuffle": track["shuffling"] = !(track["shuffling"] as? Bool ?? false)
            case "repeat": track["repeating"] = !(track["repeating"] as? Bool ?? false)
            default: break
            }
            tell(["type": "now_playing", "track": track])
        case "play": track["title"] = "Reunion"; tell(["type": "now_playing", "track": track])
        case "music_find": tell(["type": "music_found", "query": more["query"] ?? "", "items": (1...6).map { ["uri": "spotify:track:\($0)", "title": "Song \($0)", "by": "Band \($0)"] }])
        case "mail_list": tell(["type": "mail_list", "query": more["query"] ?? "", "items": (1...8).map { ["id": "m\($0)", "from": "Person \($0)", "address": "p\($0)@example.com", "subject": "Subject \($0)", "unread": $0 < 3, "date": "2026-12-30T10:0\($0):00+05:30", "text": ""] }])
        case "mail_open": tell(["type": "mail_letter", "letter": ["id": more["id"] ?? "", "from": "Person", "address": "p@example.com", "subject": "Subject", "text": "The whole email."]])
        case "spending": tell(["type": "spending", "rows": [["day": Spending.key(.now), "work": "Talking", "model": "claude", "used": 12000.0, "cost": 0.12], ["day": Spending.key(.now), "work": "Voice", "model": "deepgram", "used": 300.0, "cost": 0.02]], "models": [["id": "claude", "name": "Claude Opus 5.6", "price": "$4 in, $20 out"], ["id": "deepgram", "name": "Deepgram", "price": "a minute"]], "work": ["Talking", "Voice"], "since": "2026-12-01", "priced": "2026-12-30", "unknown": 0])
        case "approve": tell(["type": "card", "id": more["id"] ?? "", "kind": "approval", "data": ["verb": "send", "fields": more["fields"] ?? [:], "status": "done", "note": "Sent."]])
        case "reject": tell(["type": "card_removed", "id": more["id"] ?? ""])
        default: break
        }
    }

    static func files(_ what: String) -> [String: Any] {
        what == "places" ? ["items": [["name": "Desktop", "path": "/Users/me/Desktop"], ["name": "Documents", "path": "/Users/me/Documents"]]]
            : ["items": (1...6).map { ["name": "File \($0).txt", "path": "/Users/me/Desktop/File \($0).txt", "kind": "file", "size": 1200 * $0, "changed": 1_798_600_000.0 + Double($0)] }]
    }
}
#endif
