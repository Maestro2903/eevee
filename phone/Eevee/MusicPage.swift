import SwiftUI

@MainActor @Observable final class Covers {
    static let shared = Covers()
    private var kept: [URL: UIImage] = [:]
    @ObservationIgnored private var asked: Set<URL> = []
    @ObservationIgnored private var order: [URL] = []

    func of(_ url: URL?) -> UIImage? { url.flatMap { kept[$0] } }

    func want(_ url: URL?) {
        guard let url, url.isFileURL || url.scheme == "https", asked.insert(url).inserted else { return }
        Task {
            let data = url.isFileURL ? try? Data(contentsOf: url) : try? await URLSession.shared.data(from: url).0
            guard let data, let image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 640, height: 640)) else { asked.remove(url); return }
            order.append(url)
            if order.count > 60 { let old = order.removeFirst(); kept[old] = nil; asked.remove(old) }
            withAnimation(.easeOut(duration: 0.25)) { kept[url] = image }
        }
    }
}

struct Art: View {
    let url: URL?
    var radius: CGFloat = 0
    var body: some View {
        Color.panel.overlay {
            if let image = Covers.shared.of(url) { Image(uiImage: image).resizable().scaledToFill().id(url).transition(.opacity) } else { Icon("music_note_2", size: 22).foregroundStyle(.secondary) }
        }
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .onChange(of: url, initial: true) { Covers.shared.want(url) }
    }
}

struct NowPlaying: View {
    let model: PhoneModel
    let track: Track
    let open: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Art(url: track.artwork, radius: 9).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.ui(15, .medium)).lineLimit(1)
                        HStack(spacing: 6) {
                            if track.playing { SoundBars(playing: true, count: 4, width: 13, height: 11).transition(.opacity) } else { Icon(track.place == "On your Mac" ? "desktop" : "phone", size: 13).transition(.opacity) }
                            Text(track.artist).lineLimit(1)
                        }
                        .font(.ui(13)).foregroundStyle(.secondary).accessibilityElement(children: .ignore).accessibilityLabel("\(track.artist). \(track.place)")
                    }
                    .id(track.title + track.artist).transition(.blurReplace)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(Press())
            Button { model.music("previous") } label: { Icon("previous_filled", size: 20).frame(width: 38, height: 44).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel("Previous")
            Button { model.music("toggle") } label: { Swap(name: track.playing ? "pause_filled" : "play_filled", size: 22).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel(track.playing ? "Pause" : "Play")
            Button { model.music("next") } label: { Icon("next_filled", size: 20).frame(width: 40, height: 44).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel("Next")
        }
        .padding(.leading, 9).padding(.trailing, 6).frame(minHeight: 58)
        .background { CoverGlow(url: track.artwork).clipShape(.rect(cornerRadius: 18, style: .continuous)) }
        .animation(.smooth(duration: 0.35), value: track.title).animation(.quick, value: track.playing).tuned(track.artwork)
    }
}

struct MusicPage: View {
    let model: PhoneModel
    @Bindable private var prefs = Prefs.shared
    @State private var query = ""
    @State private var loud: Double?

    var body: some View {
        Page(title: "Music") {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if model.ready {
                        Picker("Play on", selection: $prefs.playsHere) { Text("On your Mac").tag(false); Text("On this iPhone").tag(true) }.pickerStyle(.segmented).onChange(of: prefs.playsHere) { model.tellWhereMusicPlays() }
                        if prefs.playsHere { Text("Songs you choose play in Spotify on this iPhone. If Spotify is asleep, it opens for a moment. This needs Spotify Premium.").font(.ui(14)).foregroundStyle(.secondary).padding(.top, -14) }
                    }
                    if !model.ready { inSpotify }
                    if query.isEmpty {
                        if let track = model.track, model.ready { player(track) }
                        if model.ready, model.track != nil, let problem = model.problems[.music] { Text(problem).font(.ui(15)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
                        if !model.playlists.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Your playlists").font(.ui(20, .semibold))
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 16)], spacing: 20) {
                                    ForEach(model.playlists) { p in
                                        Button { model.play(p.id) } label: {
                                            VStack(alignment: .leading, spacing: 8) { Art(url: p.artwork, radius: 14).aspectRatio(1, contentMode: .fit); Text(p.title).font(.ui(15, .medium)).lineLimit(1) }.contentShape(.rect)
                                        }
                                        .buttonStyle(Press()).accessibilityHint(hint)
                                    }
                                }
                            }
                        }
                    } else if model.ready {
                        LazyVStack(spacing: 2) { ForEach(model.songs) { song($0) } }
                    }
                }
                .padding(Space.page).frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay { blank }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Songs, artists or albums")
            .task(id: "\(model.ready) \(query)") {
                let asked = query.trimmingCharacters(in: .whitespaces)
                if asked.isEmpty { if model.playlists.isEmpty { model.findMusic("") }; return }
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { model.findMusic(asked) }
            }
            .task(id: model.ready) { while !Task.isCancelled, model.ready { model.music("refresh"); try? await Task.sleep(for: .seconds(10)) } }
        }
    }

    @ViewBuilder private var blank: some View {
        if !model.ready { EmptyView() }
        else if let problem = model.problems[.music], model.track == nil || !query.isEmpty { Blank(icon: "plug_connected", title: "Spotify isn’t ready", text: problem) }
        else if !query.isEmpty, model.songs.isEmpty { if model.loading.contains(.music) { ProgressView() } else { Blank(icon: "search", title: "Nothing found", text: "Try other words.") } }
        else if query.isEmpty, model.track == nil, model.playlists.isEmpty { if model.loading.contains(.music) { ProgressView() } else { Blank(icon: "music_note_2", title: "Nothing is playing", text: "Search for something to play on your Mac.") } }
    }

    private var asked: String { query.trimmingCharacters(in: .whitespaces) }

    private var inSpotify: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Icon("spotify", size: 26).frame(width: 48, height: 48).background(Color.soft, in: .rect(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Playing from Spotify").font(.ui(17, .semibold))
                    Text("Your Mac is away, so songs open in Spotify on this iPhone.").font(.ui(14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button {
                if asked.isEmpty { Task { if let problem = await PhoneApps.does(["action": "open_app", "what": "Spotify"])["problem"] as? String { model.notice = problem } } } else { model.play(asked) }
            } label: {
                Text(asked.isEmpty ? "Open Spotify" : "Find “\(asked)” in Spotify").lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
            }
            .buttonStyle(InkButton())
        }
        .padding(18).background(Color.panel, in: .rect(cornerRadius: 22, style: .continuous)).animation(.quick, value: asked.isEmpty)
    }

    private func player(_ t: Track) -> some View {
        VStack(spacing: 20) {
            Art(url: t.artwork, radius: 26).aspectRatio(1, contentMode: .fit).frame(maxWidth: 300).scaleEffect(t.playing ? 1 : 0.92).animation(.spring(duration: 0.5, bounce: 0.2), value: t.playing).shadow(color: .black.opacity(0.18), radius: 22, y: 12)
            HStack(spacing: 14) {
                SongTitle(title: t.title, artist: t.artist, size: 21, spacing: 3)
                SoundBars(playing: t.playing, width: 28, height: 24)
            }
            SongProgress(model: model, track: t)
            HStack(spacing: 0) {
                control("arrow_shuffle", "Shuffle", 20, on: t.shuffling) { model.music("shuffle") }
                control("previous_filled", "Previous", 26) { model.music("previous") }
                Button { model.music("toggle") } label: {
                    PlayDot(playing: t.playing, size: 72)
                }
                .buttonStyle(Press()).accessibilityLabel(t.playing ? "Pause" : "Play")
                control("next_filled", "Next", 26) { model.music("next") }
                control("arrow_repeat_all", "Repeat", 20, on: t.repeating) { model.music("repeat") }
            }
            HStack(spacing: 14) {
                Icon("speaker_0", size: 18).foregroundStyle(.secondary)
                Slide(value: (loud ?? t.volume) / 100, label: "Volume on your Mac") { part, done in loud = done ? nil : part * 100; if done { model.music("volume", part * 100) } }
                Icon("speaker_2", size: 18).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity).tuned(t.artwork)
    }

    private func control(_ icon: String, _ label: String, _ size: CGFloat, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: size).frame(maxWidth: .infinity, minHeight: 60).opacity(["Shuffle", "Repeat"].contains(label) && !on ? 0.45 : 1)
                .overlay(alignment: .bottom) { if on { Dot().frame(width: 5, height: 5).offset(y: -8) } }.contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func song(_ s: Song) -> some View {
        Button { model.play(s.id) } label: {
            HStack(spacing: 14) {
                Art(url: s.artwork, radius: 9).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) { Text(s.title).font(.ui(16, .medium)).lineLimit(1); Text(s.by).font(.ui(14)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8).padding(.horizontal, 10).contentShape(.rect)
        }
        .buttonStyle(RowPress()).padding(.horizontal, -10).accessibilityHint(hint)
        .contextMenu { Button("Play now") { model.play(s.id) }; if !prefs.playsHere { Button("Add to the queue") { model.queue(s.id) } } }
    }

    private var hint: String { prefs.playsHere || !model.ready ? "Opens it in Spotify on this iPhone" : "Plays it on your Mac" }
}

struct Swap: View {
    let name: String
    let size: CGFloat
    var body: some View { ZStack { Icon(name, size: size).id(name).transition(.scale(scale: 0.6).combined(with: .opacity)) }.frame(width: size, height: size).animation(.quick, value: name) }
}

struct PlayDot: View {
    let playing: Bool
    var size: CGFloat = 52
    @Environment(\.tune) private var tune
    @Environment(\.onTune) private var onTune
    var body: some View { Swap(name: playing ? "pause_filled" : "play_filled", size: size * 0.42).foregroundStyle(onTune).frame(width: size, height: size).background(tune, in: .circle).contentShape(.circle) }
}

private struct Dot: View {
    @Environment(\.tune) private var tune
    var body: some View { Circle().fill(tune) }
}

struct SongProgress: View {
    let model: PhoneModel
    let track: Track
    @State private var seeking: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: track.playing ? 0.5 : 60)) { now in
            let at = seeking ?? track.elapsed(at: now.date)
            VStack(spacing: 2) {
                Slide(value: at / max(1, track.duration), label: "Position") { part, done in seeking = done ? nil : part * track.duration; if done { model.music("seek", part * track.duration) } }
                HStack { Text(Self.clock(at)); Spacer(); Text("-" + Self.clock(max(0, track.duration - at))) }.font(.ui(12)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    static func clock(_ seconds: Double) -> String { let s = seconds.isFinite ? Int(min(seconds, 359_999)) : 0; return "\(s / 60):" + String(format: "%02d", s % 60) }
}

struct Slide: View {
    let value: Double
    let label: String
    let change: (_ part: Double, _ done: Bool) -> Void
    @GestureState private var held = false
    @Environment(\.tune) private var tune
    @State private var last: Double?

    var body: some View {
        GeometryReader { room in
            let part = min(1, max(0, value)), tall: CGFloat = held ? 11 : 6
            ZStack(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.14)); Capsule().fill(tune).frame(width: room.size.width * part) }
                .frame(height: tall).frame(maxHeight: .infinity).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($held) { _, now, _ in now = true }
                    .onChanged { if last == nil { Haptic.picked.play() }; let part = min(1, max(0, $0.location.x / max(1, room.size.width))); last = part; change(part, false) })
        }
        .frame(height: 30).animation(.quick, value: held)
        .onChange(of: held) { if !held, let part = last { last = nil; change(part, true) } }
        .accessibilityElement().accessibilityLabel(label).accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { change(min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05))), true) }
    }
}
