import EventKit
import SwiftUI

struct Home: View {
    let model: EeveeModel
    let slide: Namespace.ID
    @Environment(\.column) private var column
    @State private var folders: [URL] = []

    private static let gap: CGFloat = 14

    var body: some View {
        GeometryReader { room in
            let width = min(room.size.width - 48, column), wide = width >= 640
            let cell = max(120, (width - Self.gap * (wide ? 3 : 1)) / (wide ? 4 : 2))
            let grid = wide ? cell * 2 + Self.gap : 0
            let chats = !model.talks.isEmpty && room.size.height > 56 + 24 + grid + Self.gap + 26 + Self.chat + 40
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    hello
                    if wide {
                        HStack(alignment: .top, spacing: Self.gap) {
                            mail(rows: Int((grid - 54) / Self.letter)).frame(width: grid, height: grid)
                            VStack(spacing: Self.gap) {
                                HStack(spacing: Self.gap) { day(cell); music }.frame(height: cell)
                                places(4).frame(height: cell)
                            }
                            .frame(width: grid)
                        }
                    } else {
                        VStack(spacing: Self.gap) {
                            HStack(spacing: Self.gap) { day(cell); music }.frame(height: cell)
                            mail(rows: 4)
                            places(4).frame(height: 180)
                        }
                    }
                    if chats || !wide && !model.talks.isEmpty { recent(wide ? 4 : 2).transition(.fluid) }
                }
                .frame(width: max(0, width)).padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: room.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .animation(.fluid, value: wide).animation(.fluid, value: chats).animation(.fluid, value: model.letters)
            .steadyWhileDragging()
            .fadedEdges()
        }
        .task {
            folders = Self.recentFolders()
            model.refreshHome()
        }
    }

    private var hello: some View {
        HStack(spacing: 15) {
            Button { model.toggleTalk() } label: {
                Orb(phase: model.phase, audio: model.audio, shape: model.bodyShape, tint: model.bodyColor, feeling: model.feeling, resting: model.phase == .asleep, saving: true)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(Press()).matchedGeometryEffect(id: "eevee", in: slide).accessibilityLabel("Talk to Eevee").help("Talk to Eevee")
            Text(model.name.isEmpty ? greeting : "\(greeting), \(model.name)").font(.ui(30, .semibold)).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        return hour < 5 ? "Still up" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
    }

    private func day(_ cell: CGFloat) -> some View {
        let most = cell < 158 ? 1 : 2, next = Plan.once(model.today.filter { $0.allDay || $0.kind == .reminder || ($0.end ?? $0.start ?? .distantPast) > .now }).prefix(most)
        return Widget {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.todayIs, format: .dateTime.weekday(.wide)).font(.ui(13, .medium)).foregroundStyle(.secondary)
                Text(model.todayIs, format: .dateTime.day()).contentTransition(.numericText()).font(.ui(38, .semibold)).tracking(-1).padding(.top, -1)
                Spacer(minLength: 6)
                if !model.calendarAllowed, model.google.access == nil {
                    Button("Show my calendar") { model.allowCalendar() }.buttonStyle(.plain).font(.ui(13, .medium)).underline(color: .primary.opacity(0.35))
                } else if next.isEmpty {
                    Text(model.today.isEmpty ? "Nothing today" : "Nothing more today").font(.ui(13)).foregroundStyle(.secondary)
                } else {
                    ForEach(next) { plan in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 1.5).fill(.primary.opacity(plan.kind == .event ? 0.9 : 0.35)).frame(width: 3, height: 28)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(plan.title).font(.ui(13, .medium)).lineLimit(1)
                                Text(plan.allDay || plan.start == nil ? "All day" : plan.start!.formatted(date: .omitted, time: .shortened)).font(.ui(12)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 5).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var music: some View {
        Widget {
            if let track = model.track {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        Button { model.place = .music } label: { Cover(url: track.artwork, size: 68, radius: 10) }
                            .buttonStyle(Press()).accessibilityLabel("Open Music")
                        Spacer(minLength: 0)
                        Button { model.music("toggle") } label: {
                            PlayDot(playing: track.playing)
                        }
                        .buttonStyle(Press()).accessibilityLabel(track.playing ? "Pause" : "Play")
                    }
                    Spacer(minLength: 6)
                    HStack(alignment: .bottom, spacing: 8) {
                        SongTitle(title: track.title, artist: track.artist, size: 14, spacing: 1)
                        SoundBars(playing: track.playing, count: 4, width: 16, height: 14).padding(.bottom, 2)
                    }
                    Scrubber(model: model, track: track, times: .none).padding(.top, 1).padding(.bottom, -5)
                }
                .tuned(track.artwork)
            } else {
                Button { model.spotifyConnected ? model.place = .music : model.connectSpotify() } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Icon("music_note_2", size: 24)
                        Spacer(minLength: 6)
                        Text("Music").font(.ui(14, .semibold))
                        Text(model.spotifyConnected ? "Nothing is playing" : "Connect Spotify").font(.ui(13)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private static let letter: CGFloat = 63

    private func mail(rows: Int) -> some View {
        Widget(edge: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Heading("Mail", note: unread) { model.place = .mail }
                if model.mailAddress.isEmpty {
                    VStack(spacing: 12) {
                        Text("Your latest emails, here.").foregroundStyle(.secondary)
                        Button("Connect Gmail") { model.place = .mail }.buttonStyle(QuietButton())
                    }
                    .padding(.vertical, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.letters.isEmpty {
                    Text(model.mailLoading ? "Checking for mail" : "No new mail").foregroundStyle(.secondary)
                        .padding(.vertical, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(model.letters.prefix(max(1, rows))) { l in
                        LetterRow(letter: l, selected: false, pictured: true) { model.openInMail(l) }.frame(height: Self.letter - 1)
                    }
                }
            }
        }
    }

    private var unread: String {
        model.unread == 0 ? "" : "\(model.unread) unread"
    }

    private func places(_ count: Int) -> some View {
        Widget(edge: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Heading("Recent folders", inset: 8) { model.place = .files }
                if folders.isEmpty { Text("No recent folders").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                GeometryReader { room in
                    let icon = max(44, min(84, room.size.height - 50, room.size.width / CGFloat(count) - 18))
                    HStack(spacing: 2) {
                        ForEach(folders.prefix(count), id: \.self) { url in
                            RowButton(radius: 12) { model.show(url) } content: {
                                VStack(spacing: 4) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: icon, height: icon)
                                    Text(url.lastPathComponent).font(.ui(13)).lineLimit(1).truncationMode(.middle)
                                }
                                .padding(.horizontal, 6).padding(.top, 4).padding(.bottom, 9).frame(maxWidth: .infinity)
                            }
                            .help(url.path)
                        }
                    }
                    .frame(width: room.size.width, height: room.size.height)
                }
                }
            }
        }
    }

    private static let chat: CGFloat = 118

    private func recent(_ count: Int) -> some View {
        HStack(spacing: Self.gap) {
            ForEach(model.talks.prefix(count)) { talk in
                Button { model.open(talk) } label: {
                    Widget {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(talk.title).font(.ui(14, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(talk.last).font(.ui(13)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .buttonStyle(Press()).accessibilityLabel("Chat, \(talk.title)")
            }
            ForEach(0..<max(0, count - model.talks.count), id: \.self) { _ in Color.clear }
        }
        .frame(height: Self.chat).padding(.top, Self.gap - 24)
    }

    private static func recentFolders() -> [URL] {
        let env = ProcessInfo.processInfo.environment
        let home = env["EEVEE_DEMO"] == "1" ? env["EEVEE_DEMO_DIR"].map { URL(filePath: $0) } ?? .temporaryDirectory : FileManager.default.homeDirectoryForCurrentUser
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]
        let all = ["Developer", "Documents", "Projects"].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: home.appending(path: $0), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        }
        return all.compactMap { u in (try? u.resourceValues(forKeys: keys)).flatMap { $0.isDirectory == true ? (u, $0.contentModificationDate ?? .distantPast) : nil } }
            .sorted { $0.1 > $1.1 }.prefix(4).map(\.0)
    }
}

private struct Widget<Content: View>: View {
    var edge: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content.padding(edge)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.panel.opacity(0.8), in: .rect(cornerRadius: 24, style: .continuous))
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
    }
}

private struct Heading: View {
    let title: String
    let note: String
    let inset: CGFloat
    let open: () -> Void

    init(_ title: String, note: String = "", inset: CGFloat = 12, open: @escaping () -> Void) { (self.title, self.note, self.inset, self.open) = (title, note, inset, open) }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 3) {
                Text(title).font(.ui(15, .semibold))
                Icon("chevron_right", size: 14).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(note).font(.ui(13)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, inset).frame(height: 34).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Open \(title)")
    }
}
