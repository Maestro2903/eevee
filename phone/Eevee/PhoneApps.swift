import AVFoundation
import Contacts
import UIKit
import UserNotifications

@MainActor
enum PhoneApps {
    static let known: [String: String] = [
        "whatsapp": "whatsapp://", "instagram": "instagram://app", "youtube": "youtube://", "spotify": "spotify://", "maps": "maps://", "apple maps": "maps://", "google maps": "comgooglemaps://",
        "music": "music://", "apple music": "music://", "photos": "photos-redirect://", "calendar": "calshow://", "notes": "mobilenotes://", "reminders": "x-apple-reminderkit://", "files": "shareddocuments://",
        "mail": "message://", "messages": "sms://", "phone": "mobilephone-recents://", "facetime": "facetime://", "shortcuts": "shortcuts://", "app store": "itms-apps://apps.apple.com", "podcasts": "podcasts://",
        "books": "ibooks://", "health": "x-apple-health://", "wallet": "shoebox://", "find my": "findmy://", "weather": "weather://", "clock": "clock-alarm://", "translate": "translate://", "news": "applenews://",
        "telegram": "tg://", "snapchat": "snapchat://", "facebook": "fb://", "messenger": "fb-messenger://", "x": "twitter://", "twitter": "twitter://", "threads": "barcelona://", "reddit": "reddit://",
        "linkedin": "linkedin://", "discord": "discord://", "slack": "slack://", "notion": "notion://", "netflix": "nflx://", "prime video": "aiv://", "hotstar": "hotstar://", "gmail": "googlegmail://",
        "chrome": "googlechrome://", "google": "google://", "google drive": "googledrive://", "zoom": "zoomus://", "teams": "msteams://", "uber": "uber://", "ola": "olacabs://", "swiggy": "swiggy://", "zomato": "zomato://",
        "amazon": "com.amazon.mobile.shopping://", "flipkart": "flipkart://", "paytm": "paytmmp://", "phonepe": "phonepe://", "google pay": "tez://", "gpay": "tez://", "claude": "claude://", "chatgpt": "chatgpt://", "github": "github://",
    ]

    static func address(of app: String) -> URL? {
        let name = app.lowercased().replacingOccurrences(of: " app", with: "").trimmingCharacters(in: .whitespaces)
        return known[name].flatMap(URL.init(string:))
    }

    static func song(_ what: String) -> URL? {
        let what = what.trimmingCharacters(in: .whitespacesAndNewlines)
        if what.wholeMatch(of: #/spotify:(track|album|playlist|artist):[A-Za-z0-9]{10,40}/#) != nil { return URL(string: what) }
        guard !what.isEmpty, let words = what.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "spotify:search:" + words)
    }

    static func does(_ e: [String: Any]) async -> [String: Any] {
        let what = e["what"] as? String ?? "", words = e["words"] as? String ?? ""
        switch e["action"] as? String {
        case "battery":
            UIDevice.current.isBatteryMonitoringEnabled = true
            let level = UIDevice.current.batteryLevel
            return level < 0 ? problem("The iPhone doesn’t say.") : ["percent": Int((level * 100).rounded()), "charging": [.charging, .full].contains(UIDevice.current.batteryState)]
        case "flashlight": return light(on: what.lowercased() != "off")
        case "timer": return await timer(minutes: e["minutes"] as? Double ?? 0, for: what)
        case "open_app":
            guard let url = address(of: what) else { return problem("iOS doesn’t let Eevee open \(what) by name. A shortcut in the Shortcuts app can, and Eevee can run that.") }
            return await open(url, "opened", what, failed: "\(what) isn’t on this iPhone.")
        case "music":
            guard let url = song(what) else { return problem("Say what to play.") }
            return await open(url, "opened_in_spotify_on_iphone", what, failed: "Spotify isn’t on this iPhone.")
        case "directions":
            var c = URLComponents(string: "maps://")!
            c.queryItems = [URLQueryItem(name: "daddr", value: what)]
            return await open(c.url, "showing_directions_to", what)
        case "run_shortcut":
            var c = URLComponents(string: "shortcuts://run-shortcut")!
            c.queryItems = [URLQueryItem(name: "name", value: what)] + (words.isEmpty ? [] : [URLQueryItem(name: "input", value: "text"), URLQueryItem(name: "text", value: words)])
            return await open(c.url, "started", what)
        case "call", "text", "whatsapp":
            let found: (name: String, number: String)
            switch await person(what) { case .success(let p): found = p; case .failure(let p): return problem(p.errorDescription ?? "") }
            var c: URLComponents
            switch e["action"] as? String {
            case "call": c = URLComponents(string: "tel:\(found.number)")!
            case "text": c = URLComponents(string: "sms:\(found.number)")!; c.queryItems = [URLQueryItem(name: "body", value: words)]
            default: c = URLComponents(string: "https://wa.me/\(found.number.filter(\.isNumber))")!; c.queryItems = [URLQueryItem(name: "text", value: words)]
            }
            return await open(c.url, "ready_for_them_to_press", found.name)
        default: return problem("This version of the iPhone app can’t do that. Install the latest one.")
        }
    }

    private static func problem(_ text: String) -> [String: Any] { ["problem": text] }

    private static func open(_ url: URL?, _ key: String, _ name: String, failed: String = "It couldn’t be opened.") async -> [String: Any] {
        guard let url else { return problem(failed) }
        guard UIApplication.shared.applicationState == .active else { return problem("Eevee isn’t in front on the iPhone, and iOS lets only the app in front open another. Ask them to open Eevee first.") }
        return await UIApplication.shared.open(url) ? [key: name] : problem(failed)
    }

    private static func light(on: Bool) -> [String: Any] {
        guard let camera = AVCaptureDevice.default(for: .video), camera.hasTorch, (try? camera.lockForConfiguration()) != nil else { return problem("The flashlight can’t be used now.") }
        camera.torchMode = on ? .on : .off
        camera.unlockForConfiguration()
        return ["flashlight": on ? "on" : "off"]
    }

    private static func timer(minutes: Double, for what: String) async -> [String: Any] {
        guard minutes > 0 else { return problem("Say how long.") }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return problem("Notifications are off for Eevee on the iPhone. They’re in its Settings, under Apps, then Eevee.") }
        let note = UNMutableNotificationContent()
        (note.title, note.body, note.sound, note.interruptionLevel) = (what.isEmpty ? "Time’s up" : what, what.isEmpty ? "Your timer has ended." : "Time’s up.", .default, .timeSensitive)
        do { try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: note, trigger: UNTimeIntervalNotificationTrigger(timeInterval: minutes * 60, repeats: false))) } catch { return problem("The timer couldn’t be set.") }
        return ["timer_set_on_iphone_for_minutes": minutes]
    }

    struct NotFound: LocalizedError { let errorDescription: String? }

    private static func person(_ who: String) async -> Result<(name: String, number: String), NotFound> {
        let digits = who.filter { $0.isNumber || $0 == "+" }
        if digits.count >= 3, who.allSatisfy({ !$0.isLetter }) { return .success((who, digits)) }
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { return .failure(.init(errorDescription: "Eevee can’t see the contacts on the iPhone. It’s allowed in the iPhone’s Settings, under Apps, then Eevee. Or say the number.")) }
        let name = who
        let found = await Task.detached { () -> [(String, String)] in
            let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor]
            let all = (try? CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []
            return all.compactMap { c in
                let numbers = c.phoneNumbers, best = numbers.first { [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone, CNLabelPhoneNumberMain].contains($0.label) } ?? numbers.first
                return best.map { (CNContactFormatter.string(from: c, style: .fullName) ?? name, $0.value.stringValue.filter { $0.isNumber || $0 == "+" }) }
            }
        }.value
        return choose(found, who)
    }

    static func choose(_ found: [(String, String)], _ who: String) -> Result<(name: String, number: String), NotFound> {
        let exact = found.filter { $0.0.localizedCaseInsensitiveCompare(who) == .orderedSame }
        if let one = exact.count == 1 ? exact.first : found.count == 1 ? found.first : nil { return .success((one.0, one.1)) }
        return .failure(.init(errorDescription: found.isEmpty ? "Nobody called \(who) with a number is in the contacts." : "Several fit: \(found.prefix(5).map(\.0).joined(separator: ", ")). Ask which."))
    }
}
