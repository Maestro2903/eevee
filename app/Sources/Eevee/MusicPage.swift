import SwiftUI

struct MusicPage: View {
    @Bindable var model: EeveeModel
    @State private var query = ""
    @State private var searched = ""
    @State private var kind = "track"
    @State private var close = false
    @State private var narrow = false
    @Namespace private var hero

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Music") {
                if model.spotifyConnected { SearchBox(prompt: "Search Spotify", text: $query, submit: search).frame(maxWidth: 300) }
            }
            ZStack {
                if close, let track = model.track { NowPlaying(model: model, track: track, hero: hero).transition(.opacity) }
                else if model.spotifyConnected { shelves.transition(.fluid) }
                else {
                    Blank(text: "Connect Spotify to search and play music here.") {
                        Button("Connect Spotify") { model.connectSpotify() }.buttonStyle(InkButton())
                    }
                    .transition(.fluid)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let track = model.track {
                PlayerBar(model: model, track: track, close: $close, narrow: narrow, hero: hero).padding(.horizontal, 14).padding(.bottom, 14).padding(.top, 8)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 720 } action: { narrow = $0 }
        .animation(.spring(duration: 0.5, bounce: 0.08), value: close)
        .animation(.fluid, value: searched.isEmpty).animation(.fluid, value: model.songs).animation(.fluid, value: model.playlists)
        .onExitCommand { close = false }
        .task(id: model.spotifyConnected) {
            guard model.spotifyConnected else { return }
            model.music("refresh")
            if model.playlists.isEmpty { model.findMusic("", kind: "playlist") }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled && query != searched { search() }
        }
    }

    private func search() {
        searched = query.trimmingCharacters(in: .whitespaces)
        if !searched.isEmpty { close = false; model.findMusic(searched, kind: kind) }
    }

    private var shelves: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if searched.isEmpty {
                    if let problem = model.musicProblem { Text(problem).foregroundStyle(.secondary) }
                    else if model.playlists.isEmpty { Text("Search for a song, an album or an artist.").foregroundStyle(.secondary) }
                    else {
                        Text("Your playlists").font(.ui(20, .semibold))
                        CoverGrid(model: model, items: model.playlists)
                    }
                } else {
                    HStack(spacing: 6) {
                        ForEach([("track", "Songs"), ("album", "Albums"), ("artist", "Artists"), ("playlist", "Playlists")], id: \.0) { id, name in
                            RowButton(selected: kind == id, radius: 16) { kind = id; search() } content: {
                                Text(name).padding(.horizontal, 13).frame(height: 32)
                            }
                            .accessibilityAddTraits(kind == id ? .isSelected : [])
                        }
                    }
                    .padding(.leading, -13)
                    results
                }
            }
            .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var results: some View {
        if let problem = model.musicProblem {
            Text(problem).foregroundStyle(.secondary)
        } else if model.songs.isEmpty {
            Text(model.musicLoading ? "Searching" : "Spotify has nothing for “\(searched)”.").foregroundStyle(.secondary)
        } else if model.songs.allSatisfy({ $0.id.hasPrefix("spotify:track:") }) {
            VStack(spacing: 0) { ForEach(model.songs) { SongRow(model: model, song: $0) } }
                .padding(.horizontal, -10).opacity(model.musicLoading ? 0.5 : 1)
        } else {
            CoverGrid(model: model, items: model.songs).opacity(model.musicLoading ? 0.5 : 1)
        }
    }
}

private struct CoverGrid: View {
    let model: EeveeModel
    let items: [Song]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 142, maximum: 210), spacing: 20, alignment: .top)], alignment: .leading, spacing: 24) {
            ForEach(items) { CoverTile(model: model, item: $0) }
        }
    }
}

private struct CoverTile: View {
    let model: EeveeModel
    let item: Song
    @State private var hovering = false

    var body: some View {
        Button { model.play(item) } label: {
            VStack(alignment: .leading, spacing: 9) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { Art(url: item.artwork) }
                    .clipShape(item.id.hasPrefix("spotify:artist:") ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 12, style: .continuous)))
                    .overlay(alignment: .bottomTrailing) {
                        Icon("play_filled", size: 17).foregroundStyle(Color.onMarker).frame(width: 40, height: 40)
                            .background(Color.marker, in: .circle).padding(9)
                            .opacity(hovering ? 1 : 0).offset(y: hovering ? 0 : 5)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).fontWeight(.medium).lineLimit(1)
                    if !item.by.isEmpty { Text(item.by).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(Press()).onHover { hovering = $0 }
        .animation(.quick, value: hovering)
        .accessibilityLabel("Play \(item.title)")
    }
}

struct SongRow: View {
    let model: EeveeModel
    let song: Song
    @State private var hovering = false

    private var playing: Bool { model.track?.title == song.title && model.track?.playing == true }

    var body: some View {
        RowButton { model.play(song) } content: {
            HStack(spacing: 12) {
                Cover(url: song.artwork, size: 42)
                    .overlay {
                        if hovering {
                            Color.black.opacity(0.5).clipShape(.rect(cornerRadius: 6))
                            Icon("play_filled", size: 17).foregroundStyle(.white)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).foregroundStyle(playing ? Color.ink : .primary).lineLimit(1)
                    Text(song.by).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if playing { SoundBars(playing: true, count: 4, width: 16, height: 14).tuned(song.artwork) }
                if hovering && song.id.hasPrefix("spotify:track:") {
                    IconButton("text_bullet_list_add", "Play next", size: 17) { model.queue(song) }
                }
                if song.duration > 0 {
                    Text(clock(song.duration)).font(.ui(13).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).frame(height: 58)
        }
        .onHover { hovering = $0 }
        .accessibilityLabel("Play \(song.title) by \(song.by)")
        .accessibilityAction(named: "Play next") { model.queue(song) }
    }
}

func clock(_ seconds: Double) -> String {
    Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
}

struct Controls: View {
    let model: EeveeModel
    let track: Track
    var size: CGFloat = 40
    var full = false
    @Environment(\.tune) private var tune
    @Environment(\.onTune) private var onTune

    var body: some View {
        HStack(spacing: size * 0.2) {
            if full { mode("arrow_shuffle", "Shuffle", track.shuffling) { model.music("shuffle") } }
            IconButton("previous_filled", "Previous song", size: size * 0.45) { model.music("previous") }
            Button { model.music("toggle") } label: {
                SwapIcon(name: track.playing ? "pause_filled" : "play_filled", size: size * 0.45).foregroundStyle(onTune)
                    .frame(width: size, height: size).background(tune, in: .circle).contentShape(.circle)
            }
            .buttonStyle(Press()).accessibilityLabel(track.playing ? "Pause" : "Play").help(track.playing ? "Pause" : "Play")
            IconButton("next_filled", "Next song", size: size * 0.45) { model.music("next") }
            if full { mode("arrow_repeat_all", "Repeat", track.repeating) { model.music("repeat") } }
        }
    }

    private func mode(_ icon: String, _ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        IconButton(icon, label, size: size * 0.42, action: action).opacity(on ? 1 : 0.5)
            .overlay(alignment: .bottom) { if on { Circle().fill(tune).frame(width: 4, height: 4) } }
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PlayDot: View {
    let playing: Bool
    @Environment(\.tune) private var tune
    @Environment(\.onTune) private var onTune

    var body: some View {
        SwapIcon(name: playing ? "pause_filled" : "play_filled", size: 16).foregroundStyle(onTune)
            .frame(width: 34, height: 34).background(tune, in: .circle).contentShape(.circle)
    }
}

struct Scrubber: View {
    enum Times { case beside, below, none }
    let model: EeveeModel
    let track: Track
    var times = Times.beside
    @State private var dragging: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let at = dragging ?? track.elapsed(at: context.date)
            let bar = Bar(value: at / max(track.duration, 1), label: "Position in song") { part, done in
                dragging = done ? nil : part * track.duration
                if done { model.music("seek", part * track.duration) }
            }
            Group {
                switch times {
                case .none: bar
                case .beside: HStack(spacing: 10) { Text(clock(at)).frame(width: 38, alignment: .trailing); bar; Text(clock(track.duration)).frame(width: 38, alignment: .leading) }
                case .below: VStack(spacing: 2) { bar; HStack { Text(clock(at)); Spacer(); Text(clock(track.duration)) } }
                }
            }
            .font(.ui(12.5).monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct Bar: View {
    let value: Double
    let label: String
    let change: (_ part: Double, _ done: Bool) -> Void
    @State private var hovering = false
    @Environment(\.tune) private var tune

    var body: some View {
        GeometryReader { geo in
            let part = min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.14)).frame(height: 4)
                Capsule().fill(tune).frame(width: geo.size.width * part, height: 4)
                Circle().fill(tune).frame(width: 12, height: 12).offset(x: geo.size.width * part - 6).opacity(hovering ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { change(min(1, max(0, $0.location.x / geo.size.width)), false) }
                .onEnded { change(min(1, max(0, $0.location.x / geo.size.width)), true) })
        }
        .frame(height: 18)
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { change(min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05))), true) }
    }
}

private struct Volume: View {
    let model: EeveeModel
    let track: Track
    @State private var dragging: Double?

    var body: some View {
        HStack(spacing: 8) {
            Icon((dragging ?? track.volume) < 1 ? "speaker_0" : "speaker_2", size: 17).foregroundStyle(.secondary)
            Bar(value: (dragging ?? track.volume) / 100, label: "Volume") { part, done in
                dragging = done ? nil : part * 100
                if done { model.music("volume", part * 100) }
            }
        }
    }
}

private struct PlayerBar: View {
    let model: EeveeModel
    let track: Track
    @Binding var close: Bool
    let narrow: Bool
    let hero: Namespace.ID

    var body: some View {
        HStack(spacing: 16) {
            Button { close.toggle() } label: {
                HStack(spacing: 12) {
                    if !close { Cover(url: track.artwork, size: 52, radius: 10).matchedGeometryEffect(id: "cover", in: hero) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).fontWeight(.medium).lineLimit(1)
                        Text(track.artist).font(.ui(13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .id(track.title).transition(.fluid)
                    if narrow { Spacer(minLength: 0) }
                    SoundBars(playing: track.playing, count: 4, width: 17, height: 15)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).frame(minWidth: narrow ? nil : 170, maxWidth: narrow ? nil : 250, alignment: .leading)
            .accessibilityLabel(close ? "Back to the shelves" : "Show the cover").help(close ? "Back to the shelves" : "Show the cover")
            if narrow { Controls(model: model, track: track, size: 36) } else {
                VStack(spacing: 2) {
                    Controls(model: model, track: track, size: 34, full: true)
                    Scrubber(model: model, track: track)
                }
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
                Volume(model: model, track: track).frame(minWidth: 96, maxWidth: 150).padding(.trailing, 6)
            }
        }
        .padding(10)
        .background { CoverGlow(url: track.artwork, strength: 0.24).opacity(0.7).clipShape(.rect(cornerRadius: 20, style: .continuous)) }
        .glass(20).tuned(track.artwork)
    }
}

private struct NowPlaying: View {
    let model: EeveeModel
    let track: Track
    let hero: Namespace.ID

    var body: some View {
        GeometryReader { room in
            let side = min(420, room.size.width - 80, room.size.height - 130)
            VStack(spacing: 24) {
                Cover(url: track.artwork, size: max(120, side), radius: 18).matchedGeometryEffect(id: "cover", in: hero)
                    .shadow(color: .black.opacity(0.2), radius: 28, y: 14)
                    .scaleEffect(track.playing ? 1 : 0.94).animation(.spring(duration: 0.5, bounce: 0.2), value: track.playing)
                VStack(spacing: 5) {
                    Text(track.title).font(.ui(26, .semibold)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
                    Text(track.album.isEmpty || track.album == track.title ? track.artist : "\(track.artist), \(track.album)").font(.ui(16)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct PlayerCard: View {
    let model: EeveeModel
    let track: Track

    var body: some View {
        HStack(spacing: 18) {
            Cover(url: track.artwork, size: 128, radius: 14)
                .shadow(color: .black.opacity(track.playing ? 0.22 : 0.08), radius: track.playing ? 14 : 5, y: track.playing ? 7 : 2)
                .scaleEffect(track.playing ? 1 : 0.94).animation(.spring(duration: 0.5, bounce: 0.22), value: track.playing)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    SongTitle(title: track.title, artist: track.artist, size: 19, spacing: 3)
                    SoundBars(playing: track.playing, width: 24, height: 20).padding(.top, 3)
                }
                Scrubber(model: model, track: track, times: .below)
                Controls(model: model, track: track, size: 38, full: true).frame(maxWidth: .infinity)
            }
        }
        .padding(16).background { CoverGlow(url: track.artwork) }.tuned(track.artwork)
    }
}
