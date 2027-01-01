import AppIntents
import SwiftUI
import UserNotifications

@main
struct EeveeApp: App {
    @Environment(\.scenePhase) private var scene
    @State private var wasGone = true
    @State private var offered: String?
    @State private var model = PhoneModel.shared
    private let prefs = Prefs.shared
    private let taps = Taps()

    init() { UNUserNotificationCenter.current().delegate = taps }

    var body: some Scene {
        WindowGroup {
            Group { if model.pairing == nil { PairView(model: model) } else { Root(model: model).transition(.opacity) } }
                .font(.ui(16)).foregroundStyle(Color.ink, Color.quiet).tint(Color.ink)
                .background(Color.page.ignoresSafeArea())
                .animation(.fluid, value: model.pairing == nil)
                .preferredColorScheme(prefs.look.scheme)
                .onOpenURL { if model.open($0) { return }; offered = Pairing(code: $0.absoluteString) == nil ? nil : $0.absoluteString }
                .confirmationDialog("Connect to Eevee on “\(offered.flatMap(Pairing.init)?.mac ?? "this Mac")”?", isPresented: .init(get: { offered != nil }, set: { if !$0 { offered = nil } }), titleVisibility: .visible, presenting: offered) { code in
                    Button("Connect") { if model.pairing != nil { model.unpair() }; _ = model.pair(code) }
                } message: { _ in Text(model.pairing == nil ? "Only go on if this is the code your own Mac is showing now." : "This iPhone is connected to “\(model.pairing?.mac ?? "")”, and would leave it. Only go on if this is the code your own Mac is showing now.") }
        }
        .onChange(of: scene, initial: true) {
            #if DEBUG
            if scene == .active { model.rehearse() }
            if scene == .active, model.pairing == nil, let code = ProcessInfo.processInfo.environment["EEVEE_PAIR"] { _ = model.pair(code) }
            #endif
            if scene == .active { if wasGone { model.recover() }; model.appeared(); if prefs.startsListening, wasGone { model.talk() }; wasGone = false } else if scene == .background { wasGone = true; model.left() }
        }
    }
}

final class Taps: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent one: UNNotification) async -> UNNotificationPresentationOptions {
        one.request.content.userInfo["routine"] == nil ? [.banner, .sound, .list] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive one: UNNotificationResponse) async {
        guard one.notification.request.content.userInfo["routine"] != nil else { return }
        await MainActor.run { PhoneModel.shared.wantsRoutines = true }
    }
}

struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkIntent(), phrases: ["Talk to \(.applicationName)", "Ask \(.applicationName)", "Open \(.applicationName) and listen"], shortTitle: "Talk to Eevee", systemImageName: "waveform")
    }
}
