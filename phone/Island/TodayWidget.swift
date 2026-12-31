import SwiftUI
import WidgetKit

struct Moment: TimelineEntry { let date: Date, glance: Glance }

struct Teller: TimelineProvider {
    static let example = Glance(events: [.init(title: "Tea with Asha", start: .now.addingTimeInterval(3600), end: .now.addingTimeInterval(7200), place: "Blue Door Café")], knowsCalendar: true, unread: 3, mailAt: .now, song: .init(title: "Midnight City", artist: "M83"), songAt: .now)

    func placeholder(in context: Context) -> Moment { Moment(date: .now, glance: Self.example) }
    func getSnapshot(in context: Context, completion: @escaping (Moment) -> Void) { completion(Moment(date: .now, glance: context.isPreview ? Self.example : .read())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Moment>) -> Void) {
        let glance = Glance.read()
        completion(Timeline(entries: glance.turns(from: .now).map { Moment(date: $0, glance: glance) }, policy: .after(.now.addingTimeInterval(6 * 3600))))
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Glance.widget, provider: Teller()) { Fitted(moment: $0).containerBackground(Color.page, for: .widget) }
            .configurationDisplayName("Eevee").description("What’s next, new email and what’s playing, and a button to talk.").supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct Fitted: View {
    let moment: Moment
    @Environment(\.widgetFamily) private var family
    var body: some View { Today(glance: moment.glance, date: moment.date, small: family == .systemSmall) }
}
