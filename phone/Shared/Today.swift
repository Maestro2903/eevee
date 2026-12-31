import SwiftUI
import WidgetKit

struct Today: View {
    let glance: Glance, date: Date
    var small = false

    private var look: TalkActivity { TalkActivity(shape: glance.shape, tint: glance.tint) }

    var body: some View {
        if small {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) { Face(look: look, state: .init(phase: .listening), size: 40); Spacer(minLength: 0); if let mail = glance.mail(at: date), mail > 0 { count(mail) } }
                Spacer(minLength: 8)
                next(lines: 2)
            }
            .widgetURL(TalkActivity.talk)
        } else {
            HStack(spacing: 18) {
                SwiftUI.Link(destination: TalkActivity.talk) {
                    VStack(spacing: 10) {
                        Face(look: look, state: .init(phase: .listening), size: 62)
                        Text("Talk").font(.ui(14, .semibold)).foregroundStyle(Color.onMarker).frame(width: 76, height: 32).background(Color.marker, in: .capsule)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    next(lines: 1)
                    Color.hairline.frame(height: 1)
                    SwiftUI.Link(destination: Self.mail) { row("envelope", mail) }
                    SwiftUI.Link(destination: Self.music) { row("music.note", music) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    static let mail = URL(string: "eevee://mail")!, music = URL(string: "eevee://music")!

    private var mail: String { glance.mail(at: date).map { $0 == 0 ? "No new email" : $0 == 1 ? "1 new email" : $0 >= 40 ? "40+ new emails" : "\($0) new emails" } ?? "Mail" }
    private var music: String { glance.playing(at: date).map { $0.artist.isEmpty ? $0.title : "\($0.title), \($0.artist)" } ?? "Music" }

    private func count(_ n: Int) -> some View {
        HStack(spacing: 4) { Image(systemName: "envelope").font(.system(size: 11, weight: .semibold)); Text(n >= 40 ? "40+" : "\(n)").font(.ui(13, .semibold)) }
            .foregroundStyle(Color.marker).padding(.horizontal, 9).frame(height: 26).background(Color.soft, in: .capsule).accessibilityElement(children: .ignore).accessibilityLabel("\(n) new emails")
    }

    private func row(_ icon: String, _ words: String) -> some View {
        HStack(spacing: 9) { Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.marker).frame(width: 20); Text(words).font(.ui(14)).lineLimit(1).privacySensitive() }.foregroundStyle(Color.ink)
    }

    @ViewBuilder private func next(lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let event = glance.next(at: date) {
                Text(when(event)).font(.ui(13, .medium)).foregroundStyle(Color.marker).lineLimit(1)
                Text(event.title).font(.ui(16, .semibold)).foregroundStyle(Color.ink).lineLimit(lines).privacySensitive()
                if !event.place.isEmpty, lines == 1 || event.title.count < 16 { Text(event.place).font(.ui(13)).foregroundStyle(Color.quiet).lineLimit(1).privacySensitive() }
            } else {
                Text(glance.knowsCalendar ? "Nothing coming up" : "Ask me anything").font(.ui(16, .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                if !glance.knowsCalendar { Text("Tap to talk").font(.ui(13)).foregroundStyle(Color.quiet) }
            }
        }
    }

    private func when(_ e: Glance.Event) -> String {
        let calendar = Calendar.current, day = calendar.isDate(e.start, inSameDayAs: date) || e.start < date ? "Today" : calendar.isDate(e.start, inSameDayAs: date.addingTimeInterval(86_400)) ? "Tomorrow" : e.start.formatted(.dateTime.weekday(.wide))
        if e.allDay { return day }
        return e.start <= date ? "Now, until \(e.end.formatted(date: .omitted, time: .shortened))" : "\(day), \(e.start.formatted(date: .omitted, time: .shortened))"
    }
}
