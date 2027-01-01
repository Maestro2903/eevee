import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import Eevee

@MainActor
struct ComparedTests {
    @Test func soundGoesToTheRecogniserInLargerPiecesAndWhole() throws {
        for format in [AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true), AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)] {
            let format = try #require(format), size = AVAudioFrameCount(format.sampleRate / 100)
            var batch = WakeWord.Batch(), out: [AVAudioPCMBuffer] = [], n = 0
            for _ in 0..<50 {
                let one = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size))
                one.frameLength = size
                for i in 0..<Int(size) {
                    one.int16ChannelData?[0][i] = Int16(n % 30_000)
                    for c in 0..<Int(format.channelCount) { one.floatChannelData?[c][i] = Float(n + c) }
                    n += 1
                }
                out += batch.add(one)
            }
            if let rest = batch.rest() { out.append(rest) }
            #expect(out.count == 7 && batch.rest() == nil)
            var at = 0
            for one in out {
                for i in 0..<Int(one.frameLength) {
                    if let a = one.int16ChannelData { #expect(a[0][i] == Int16(at % 30_000)) }
                    if let a = one.floatChannelData { #expect(a[0][i] == Float(at) && a[1][i] == Float(at + 1)) }
                    at += 1
                }
            }
            #expect(at == n)
        }
    }

    @Test func theNameWakesItOnlyWhenItIsCalled() {
        for (text, call) in [("Evie, remind me to call", WakeWord.Call.yes), ("hey evie", .yes), ("so evie what's up", .yes), ("what's the weather today evie", .yes), ("thanks evie", .yes), ("ee vee open notes", .yes), ("can you evie play it", .yes),
                             ("yesterday I had dinner with Evie and her brother", .maybe), ("we went to see a film with evie", .maybe), ("hey remind me to call", .maybe), ("hey v what is it", .maybe),
                             ("hey how are you", .no), ("hey what's that", .no), ("we open the shop", .no)] {
            #expect(WakeWord.hears(text) == call, "\(text)")
        }
    }

    @Test func whatWasSaidBeforeItWokeIsSentToo() {
        let up = Uplink(), second = AVAudioPCMBuffer(pcmFormat: AudioIO.micFormat, frameCapacity: 16_000)!
        second.frameLength = 16_000
        for _ in 0..<20 { up.push(second) }
        #expect(up.sends == 64_000)
        up.hint(true)
        for _ in 0..<4 { up.push(second) }
        up.hint(true)
        #expect(up.sends == 6 * 32_000)
        for _ in 0..<20 { up.push(second) }
        #expect(up.sends <= 11 * 32_000)
        up.hint(false)
        #expect(up.sends == 64_000)
    }

    @Test func keysFollowTheKeyboard() throws {
        func layout(_ id: String) -> Data? {
            guard let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: id] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource], let source = list.first, let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
            return Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        }
        if let us = layout("com.apple.keylayout.US") { #expect(Keyboard.code("c", in: us) == kVK_ANSI_C && Keyboard.code("q", in: us) == kVK_ANSI_Q) }
        if let french = layout("com.apple.keylayout.French") { #expect(Keyboard.code("a", in: french) == kVK_ANSI_Q && Keyboard.code("q", in: french) == kVK_ANSI_A && Keyboard.code("v", in: french) == kVK_ANSI_V) }
        if let dvorak = layout("com.apple.keylayout.Dvorak") { #expect(Keyboard.code("c", in: dvorak) == kVK_ANSI_I && Hands.place(of: kVK_ANSI_Comma, command: true, in: dvorak) == kVK_ANSI_W) }
        if let french = layout("com.apple.keylayout.French") { #expect(Hands.place(of: kVK_ANSI_LeftBracket, command: true, in: french) == nil) }
        if let both = layout("com.apple.keylayout.DVORAK-QWERTYCMD") { #expect(Hands.place(of: kVK_ANSI_K, command: true, in: both) == kVK_ANSI_K && Hands.place(of: kVK_ANSI_K, command: false, in: both) == kVK_ANSI_V) }
        #expect(Hands.place(of: kVK_Return, command: false) == kVK_Return)
    }

    @Test func ownShortcutsAreReadAndWritten() throws {
        let new = Combo(kVK_ANSI_K, controlKey | cmdKey, "K")
        #expect(new.label == "⌃⌘K" && Combo(kept: new.kept) == new && Combo(kept: "40 0 K") == nil && Combo(kept: "x") == nil)
        func press(_ keys: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: keys, charactersIgnoringModifiers: keys, isARepeat: false, keyCode: code)! }
        #expect(Combo(press("k", UInt16(kVK_ANSI_K), [.control, .command])) == new)
        #expect(Combo(press("k", UInt16(kVK_ANSI_K), [.shift])) == nil && Combo(press(" ", UInt16(kVK_Space), [.option]))?.label == "⌥Space")
        for taken in [Combo(kVK_ANSI_C, cmdKey, "C"), Combo(kVK_ANSI_E, optionKey, "E"), Combo(kVK_ANSI_S, controlKey | cmdKey, "S"), Combo(kVK_Space, cmdKey, "Space"), Combo(kVK_ANSI_A, controlKey, "A"), Combo(kVK_Tab, controlKey | shiftKey, "Tab"), Combo(kVK_ANSI_H, optionKey | cmdKey, "H")] { #expect(HotKey.refuses(taken) != nil, "\(taken.label)") }
        #expect(HotKey.refuses(Combo(kVK_ANSI_8, controlKey | optionKey | shiftKey, "8")) == nil)
        #expect(HotKey.taken([]) == nil && HotKey.taken([.talk, .select])?.contains("⌃⌥E and ⌃⌥S") == true)
    }

    @Test func aCopyMadeMeanwhileIsntThrownAway() async {
        let board = NSPasteboard(name: .init("eevee-test-\(UUID())"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("before", forType: .string)
        await Selected.lending(board) { b in
            b.setString("ours", forType: .string)
            let mine = b.changeCount
            b.clearContents()
            b.setString("copied by the user", forType: .string)
            return mine
        }
        #expect(board.string(forType: .string) == "copied by the user")
    }

    @Test func theFirstAccentFollowsTheRegion() {
        #expect(EeveeModel.usualEnglish("IN") == "en-IN" && EeveeModel.usualEnglish("US") == "en-US" && EeveeModel.usualEnglish("NZ") == "en-AU" && EeveeModel.usualEnglish("DE") == "en-US" && EeveeModel.usualEnglish(nil) == "en-US")
    }

    @Test func theRelayIsSetUpAsItIsTested() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../cloud/wrangler.jsonc")
        let there = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let ours = RelaySetup.metadata(tag: nil, RelaySetup.Relay(url: "https://x.example", key: "k", mac: "m", agents: false))
        #expect(there["compatibility_date"] as? String == ours["compatibility_date"] as? String)
        let objects = try #require((there["durable_objects"] as? [String: Any])?["bindings"] as? [[String: String]])
        let bound = try #require(ours["bindings"] as? [[String: String]]).filter { $0["type"] == "durable_object_namespace" }
        #expect(objects.map { [$0["name"], $0["class_name"]] } == bound.map { [$0["name"], $0["class_name"]] })
        let steps = try #require(there["migrations"] as? [[String: Any]]), made = try #require(ours["migrations"] as? [String: Any])
        #expect(steps.last?["tag"] as? String == made["new_tag"] as? String)
        #expect(steps.map { $0["new_sqlite_classes"] as? [String] } == (made["steps"] as? [[String: Any]])?.map { $0["new_sqlite_classes"] as? [String] })
    }

    @Test func earlierMessagesComeWithoutMovingTheOnesInView() async throws {
        final class Box: ObservableObject { @Published var count = 80; @Published var atEnd = true }
        struct Chat: View {
            @ObservedObject var box: Box
            var body: some View {
                ChatStream(seen: 0, mine: false, earlier: { if box.count < 400 { box.count += 80 } }, atEnd: $box.atEnd) {
                    VStack(spacing: 0) { ForEach((400 - box.count)..<400, id: \.self) { Text("\($0)").frame(height: 40) } }
                }
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 50) }
            }
        }
        let box = Box(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: Chat(box: box))
        window.alphaValue = 0.01
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
        for _ in 0..<50 where find(window.contentView!)?.documentView?.frame.height ?? 0 < 3000 { try await Task.sleep(for: .milliseconds(50)) }
        let scroll = try #require(find(window.contentView!)), page = try #require(scroll.documentView)
        #expect(page.frame.height >= 3200 && scroll.contentView.bounds.maxY > page.frame.height - 60, "it opens at its end")
        func wheel(_ by: Int32, _ phase: Int64) {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: by, wheel2: 0, wheel3: 0)!
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            if let n = NSEvent(cgEvent: e) { scroll.scrollWheel(with: n) }
        }
        func toEnd() -> CGFloat { page.frame.height - scroll.contentView.bounds.minY }
        for (round, stop) in [(1, 1200.0), (2, -40.0)] {
            wheel(0, 1)
            for _ in 0..<120 where scroll.contentView.bounds.minY > stop { wheel(200, 2); try await Task.sleep(for: .milliseconds(8)) }
            try await Task.sleep(for: .milliseconds(200))
            #expect(box.count == 80 * round, "nothing loads while it is held")
            let end = toEnd()
            wheel(0, 4)
            for _ in 0..<60 where box.count == 80 * round { try await Task.sleep(for: .milliseconds(50)) }
            #expect(box.count == 80 * (round + 1))
            for _ in 0..<20 where abs(toEnd() - end) > 3 { try await Task.sleep(for: .milliseconds(50)) }
            #expect(abs(toEnd() - end) <= 3, "round \(round): moved by \(toEnd() - end)")
        }
    }

    @Test func aDeafMicrophoneIsTriedFourTimes() {
        var ears = Ears(), began = Date(timeIntervalSince1970: 1_000_000), tries = 0
        for _ in 0..<60 { began += 2; if ears.restarts(deaf: 5, heard: false, at: began) { tries += 1; ears.changed(at: began) } }
        #expect(tries == 4)
        ears.changed(at: began)
        #expect(ears.restarts(deaf: 5, heard: false, at: began) && !ears.restarts(deaf: 5, heard: true, at: began + 1) && !ears.restarts(deaf: 1, heard: true, at: began + 60))
    }

    @Test func aHolidayInTwoCalendarsIsShownOnce() {
        let day = Calendar.current.startOfDay(for: .now)
        func plan(_ id: String, _ title: String, _ start: Date, _ whole: Bool) -> Plan { Plan(id: id, kind: .event, title: title, start: start, end: nil, allDay: whole) }
        let all = [plan("1", "New Year’s Day", day, true), plan("2", "New Year's Day", day.addingTimeInterval(3600), true), plan("3", "Tea", day, false), plan("4", "Tea", day.addingTimeInterval(3600), false)]
        #expect(Plan.once(all).map(\.id) == ["1", "3", "4"])
    }

    @Test func everySettingIsInTheListOnce() {
        #expect(Array(SettingsPart.groups.joined()).count == SettingsPart.allCases.count && Set(SettingsPart.groups.joined()) == Set(SettingsPart.allCases))
        for part in SettingsPart.allCases { #expect(FileManager.default.fileExists(atPath: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/Icons/\(part.icon).svg").path), "\(part.icon)") }
    }

    @Test func aBigMessageComesThroughTheSocket() { #expect(Brain.mostAtOnce == 16_777_216) }

    @Test func thePlainVoiceMakesSound() async throws {
        guard ProcessInfo.processInfo.environment["CI"] == nil else { return }
        let voice = PlainVoice()
        var bytes = 0
        for await piece in voice.sound("That didn't work.", language: "en-US") { bytes += piece.count }
        #expect(bytes >= 24_000)
        let before = ContinuousClock.now
        let long = voice.sound(String(repeating: "This goes on for a while. ", count: 40), language: "en-US")
        voice.stop()
        for await _ in long {}
        #expect(ContinuousClock.now - before < .seconds(2))
    }

    @Test func aLongCommandSaysThatThereIsMore() {
        #expect(CommandLength.says("ls ~/Desktop", most: 16, wide: 52) == nil)
        #expect(CommandLength.says((1...40).map { "echo \($0)" }.joined(separator: "\n"), most: 16, wide: 52)?.contains("40 lines") == true)
        #expect(CommandLength.says(String(repeating: "x", count: 2000), most: 16, wide: 52)?.contains("2000 characters") == true)
    }

    @Test func theNewestCrashReportIsFound() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, days) in [("Eevee-1.ips", 2.0), ("Eevee-2.ips", 1), ("Eevee-3.ips", 90), ("Safari-1.ips", 0), ("Eevee-x.txt", 0)] {
            let file = folder.appending(path: name)
            try Data().write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-days * 86_400)], ofItemAtPath: file.path)
        }
        #expect(Crashes.newest(in: folder)?.lastPathComponent == "Eevee-2.ips" && Crashes.newest(in: folder.appending(path: "none")) == nil)
    }

    @Test func aCopyOnTheDiskImageIsToldToMove() {
        #expect(Updates.misplaced(URL(filePath: "/Volumes/Eevee/Eevee.app")) && Updates.misplaced(URL(filePath: "/private/var/folders/x/AppTranslocation/Y/d/Eevee.app")) && !Updates.misplaced(URL(filePath: "/Applications/Eevee.app")))
    }
}
