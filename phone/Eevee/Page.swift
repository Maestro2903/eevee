import SwiftUI

struct Page<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneModel.self) private var model: PhoneModel?
    var body: some View {
        NavigationStack {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .overlay(alignment: .top) { if let model { NoticeView(model: model, down: 56) } }
        .font(.ui(16)).foregroundStyle(Color.ink, Color.quiet).tint(Color.ink).presentationBackground(Color.page).presentationDragIndicator(.visible).presentationCornerRadius(34)
    }
}

struct NoticeView: View {
    let model: PhoneModel
    var down: CGFloat = 58

    var body: some View {
        ZStack {
            if let notice = model.notice {
                Text(notice).font(.ui(15, .medium)).lineSpacing(2).padding(.horizontal, 18).padding(.vertical, 13).floating(.rect(cornerRadius: 24)).padding(.horizontal, 20).padding(.top, down)
                    .transition(.move(edge: .top).combined(with: .opacity)).onTapGesture { model.notice = nil }.accessibilityAddTraits(.isStaticText)
                    .task(id: notice) {
                        AccessibilityNotification.Announcement(notice).post()
                        try? await Task.sleep(for: .seconds(max(4, Double(notice.count) / 14))); if !Task.isCancelled, model.notice == notice { model.notice = nil }
                    }
            }
        }
        .animation(.fluid, value: model.notice)
    }
}

struct Tall<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var room: CGFloat = 0

    var body: some View {
        ScrollView { content.frame(maxWidth: .infinity, minHeight: room) }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = max(0, $0) }
    }
}
