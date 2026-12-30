import SwiftUI

struct MailPage: View {
    let model: PhoneModel
    @State private var query = ""

    var body: some View {
        Page(title: "Mail") {
            List(model.letters) { letter in
                NavigationLink { LetterPage(model: model, letter: letter) } label: { row(letter) }
                    .listRowBackground(Color.clear).listRowInsets(.init(top: 12, leading: 20, bottom: 12, trailing: 16)).listRowSeparatorTint(Color.hairline)
            }
            .listStyle(.plain).plainPage().refreshable { model.findMail(query); try? await Task.sleep(for: .seconds(0.8)) }
            .overlay { blank }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search all your mail")
            .task(id: "\(model.link == .waitingForMac) \(model.ready) \(query)") {
                if !query.isEmpty { try? await Task.sleep(for: .milliseconds(450)) }
                if !Task.isCancelled { model.findMail(query) }
            }
        }
    }

    @ViewBuilder private var blank: some View {
        if model.letters.isEmpty {
            if !model.ready, model.googleKey == nil { Blank(icon: "mail", title: "Your Mac is away", text: "Email is read through your Mac, so it has to be awake.") }
            else if let problem = model.problems[.mail] { Blank(icon: "plug_connected", title: "Mail isn’t ready", text: problem) }
            else if model.loading.contains(.mail) { ProgressView() }
            else { Blank(icon: "mail", title: "No email", text: query.isEmpty ? "Your inbox is empty." : "Nothing matches that.") }
        }
    }

    private func row(_ l: Letter) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(l.unread ? Color.marker : .clear).frame(width: 8, height: 8).padding(.top, 7)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(l.from.isEmpty ? l.address : l.from).font(.ui(16, l.unread ? .semibold : .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    if let date = l.date { Text(Self.when(date)).font(.ui(13)).foregroundStyle(.secondary) }
                }
                Text(l.subject.isEmpty ? "No subject" : l.subject).font(.ui(15)).lineLimit(1)
                if !l.text.isEmpty { Text(l.text.replacingOccurrences(of: "\n", with: " ")).font(.ui(14)).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .accessibilityElement(children: .combine).accessibilityValue(l.unread ? "Unread" : "")
    }

    static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : Calendar.current.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.day().month(.abbreviated))
    }
}

struct LetterPage: View {
    let model: PhoneModel
    let letter: Letter
    @State private var words = ""
    @Environment(\.dismiss) private var dismiss

    private var full: Letter { model.opened[letter.id] ?? letter }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(full.subject.isEmpty ? "No subject" : full.subject).font(.ui(24, .semibold)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Text(String((full.from.isEmpty ? full.address : full.from).prefix(1)).uppercased()).font(.ui(17, .semibold)).frame(width: 42, height: 42).background(Color.panel, in: .circle)
                    VStack(alignment: .leading, spacing: 1) { Text(full.from).font(.ui(16, .medium)).lineLimit(1); Text(full.address).font(.ui(14)).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 0)
                    if let date = full.date { Text(MailPage.when(date)).font(.ui(13)).foregroundStyle(.secondary) }
                }
                if !full.text.isEmpty { Text(full.text).lineSpacing(6).textSelection(.enabled) }
                if model.opened[letter.id] == nil {
                    if let problem = model.unread[letter.id] { Text(problem).foregroundStyle(.secondary) }
                    else if !model.ready, model.googleKey == nil { Text("Your Mac has to be awake to open the whole email.").foregroundStyle(.secondary) }
                    else { ProgressView().frame(maxWidth: .infinity).padding(.top, 30) }
                } else if full.text.isEmpty { Text("This email has no words in it. It may only hold a picture or a file.").foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(Space.page)
        }
        .background(Color.page).scrollDismissesKeyboard(.interactively).navigationBarTitleDisplayMode(.inline).navigationTitle("")
        .safeAreaInset(edge: .bottom) {
            HStack(alignment: .bottom, spacing: 0) {
                TextField("Tell Eevee what to answer", text: $words, axis: .vertical).lineLimit(1...5).taps(words).padding(.leading, 18).padding(.vertical, 14)
                Button { model.answer(full, words); words = ""; model.leavePages() } label: {
                    Icon("arrow_up", size: 20).foregroundStyle(Color.onMarker).frame(width: 40, height: 40).background(Color.marker, in: .circle).padding(5).contentShape(.circle)
                }
                .buttonStyle(Press()).disabled(empty).opacity(empty ? 0.35 : 1).accessibilityLabel("Write the answer")
            }
            .floating(.rect(cornerRadius: Space.field)).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .task(id: model.link == .waitingForMac || model.ready) { model.fetchLetter(letter) }
    }

    private var empty: Bool { words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.canTalk }
}
