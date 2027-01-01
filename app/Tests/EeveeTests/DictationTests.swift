import AppKit
import AVFoundation
import Speech
import QuartzCore
import Testing
@testable import Eevee

@MainActor
struct DictationTests {
    @Test func holdingAndTappingBothWork() {
        var hold = Hold()
        #expect(hold.down(at: 10) == .start)
        #expect(hold.up(at: 12) == .finish)
        #expect(hold.down(at: 20) == .start)
        #expect(hold.up(at: 20.1) == .none && hold.locked)
        #expect(hold.up(at: 21) == .none)
        #expect(hold.down(at: 25) == .finish)
        #expect(hold.up(at: 25.1) == .none)
        #expect(hold.down(at: 30) == .start)
        #expect(hold.down(at: 30.2) == .none)
        hold.end()
        #expect(hold.up(at: 31) == .none)
        #expect(hold.down(at: 32) == .start)
    }

    @Test func fillersGoAndRealWordsStay() {
        for (said, tidy) in [("Um, so I was thinking, uh, maybe Monday.", "So I was thinking, maybe Monday."), ("I I I think so", "I think so"), ("It had had an effect", "It had had an effect"), ("The umbrella is in the hum of the city", "The umbrella is in the hum of the city"),
                             ("uh", ""), ("", ""), ("no no no", "no"), ("Hmm. Let’s go", "Let’s go"), ("Bye bye", "Bye bye"), ("The drum, um, kit", "The drum, kit"), ("Ahmed said ah yes", "Ahmed said yes"), ("He’s um-hmm happy", "He’s um-hmm happy")] {
            #expect(Tidy.light(said) == tidy, "\(said)")
        }
    }

    @Test func namesItWasTaughtAreWrittenRight() {
        let known = [("cooper netties", "Kubernetes"), ("", "Indiranagar")], words: Set = ["station", "indiana", "meet", "installs"]
        let isWord: (String) -> Bool = { words.contains($0.lowercased()) }
        #expect(Tidy.light("Meet at Indirenager station", words: known, isWord: isWord) == "Meet at Indiranagar station")
        #expect(Tidy.light("It installs cooper netties", words: known, isWord: isWord) == "It installs Kubernetes")
        #expect(Tidy.light("Indiana", words: known, isWord: isWord) == "Indiana")
        #expect(Tidy.light("indiranagar", words: known, isWord: isWord) == "indiranagar")
        #expect(Tidy.light("pay", words: [("pay", "$1 \\0")]) == "$1 \\0")
        #expect(Tidy.apart("kitten", "sitting") == 3 && Tidy.apart("", "abc") == 3 && Tidy.apart("same", "same") == 0)
    }

    @Test func longTextIsTidiedAtOnce() {
        let long = String(repeating: "um I I I went to the shop, uh, and ", count: 4000), began = Date.now
        _ = Tidy.light(long, words: [("shop", "market"), ("", "Indiranagar")]) { _ in false }
        #expect(Date.now.timeIntervalSince(began) < 3)
    }

    @Test func itFitsWhereTheCursorIs() {
        #expect(Tidy.fitted("hello", after: "d", oneLine: false) == " hello")
        #expect(Tidy.fitted("hello", after: ".", oneLine: false) == " hello")
        for before in [nil, " ", "\n", "(", "“", "@"] as [Character?] { #expect(Tidy.fitted("hello", after: before, oneLine: false) == "hello") }
        #expect(Tidy.fitted(", too", after: "d", oneLine: false) == ", too")
        #expect(Tidy.fitted("ls\nrm\r\nx", after: nil, oneLine: true) == "ls rm x")
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable"] { #expect(Dictating.runsLines(id)) }
        #expect(!Dictating.runsLines("com.tinyspeck.slackmacgap"))
    }

    @Test func itWaitsUntilTheTextWasRead() {
        var r = Receipts(began: 0)
        r.read(at: 0.01)
        r.pressed = 0.03
        #expect(r.taken == nil && !r.over(at: 7.9) && r.over(at: 8))
        r.read(at: 2)
        #expect(!r.over(at: 2.1) && r.over(at: 2.21))
        r.read(at: 2.15)
        #expect(!r.over(at: 2.3) && r.over(at: 2.36))
        var lost = Receipts(began: 0)
        lost.lost = true
        #expect(lost.over(at: 0.01))
        var broken = Receipts(began: 0)
        broken.couldNotPress = true
        #expect(!broken.over(at: 0.4) && broken.over(at: 0.5))
    }

    private func board(_ had: String) -> NSPasteboard {
        let board = NSPasteboard(name: .init("eevee-" + UUID().uuidString))
        board.clearContents()
        board.setString(had, forType: .string)
        board.setString("<b>\(had)</b>", forType: .html)
        return board
    }

    @Test func theClipboardIsGivenBackAfterASlowAppReadIt() async {
        let board = board("mine")
        defer { board.releaseGlobally() }
        var got: String?
        let end = await Handing.paste("spoken", on: board) { now in
            _ = now()
            Task { @MainActor in try? await Task.sleep(for: .seconds(0.9)); got = board.string(forType: .string) }
            return true
        }
        #expect(end == .taken && got == "spoken")
        #expect(board.string(forType: .string) == "mine" && board.string(forType: .html) == "<b>mine</b>")
    }

    @Test func aClipboardManagerThatReadsFirstChangesNothing() async {
        let board = board("mine")
        defer { board.releaseGlobally() }
        var got: String?
        let began = CACurrentMediaTime()
        let end = await Handing.paste("spoken", on: board) { now in
            _ = board.string(forType: .string)
            try? await Task.sleep(for: .milliseconds(400))
            _ = now()
            Task { @MainActor in try? await Task.sleep(for: .seconds(0.5)); got = board.string(forType: .string) }
            return true
        }
        #expect(end == .taken && got == "spoken" && CACurrentMediaTime() - began < 3)
        #expect(board.string(forType: .string) == "mine")
    }

    @Test func escapeBelongsToWhoeverAskedLast() {
        var pressed: [String] = []
        let first = HotKey(.escape) { pressed.append("first") }
        var second = HotKey(.escape) { pressed.append("second") }
        #expect(first != nil && second != nil)
        HotKey.press(.escape)
        second = nil
        HotKey.press(.escape)
        #expect(pressed == ["second", "first"])
        _ = second
        withExtendedLifetime(first) {}
    }

    @Test func whatNobodyTookStaysOnTheClipboard() async {
        let board = board("mine")
        defer { board.releaseGlobally() }
        #expect(await Handing.paste("spoken", on: board) { _ in false } == .left)
        #expect(board.string(forType: .string) == "spoken")
    }

    @Test func aCopyMadeMeanwhileWins() async {
        let board = board("mine")
        defer { board.releaseGlobally() }
        let end = await Handing.paste("spoken", on: board) { now in _ = now(); board.clearContents(); board.setString("newer", forType: .string); return true }
        #expect(end == .lost && board.string(forType: .string) == "newer")
    }

    @Test func nothingIsPressedOverAnotherCopy() async {
        let board = board("mine")
        defer { board.releaseGlobally() }
        var pressed = false
        let end = await Handing.paste("spoken", on: board) { now in
            board.clearContents()
            board.setString("newer", forType: .string)
            guard now() else { return false }
            pressed = true
            return true
        }
        #expect(end == .lost && !pressed && board.string(forType: .string) == "newer")
    }

    @Test func twoInARowGiveBackTheFirstClipboard() async {
        let board = board("mine")
        defer { board.releaseGlobally() }
        async let first = Handing.paste("one", on: board) { now in _ = now(); _ = board.string(forType: .string); return true }
        let second = await Handing.paste("two", on: board) { now in _ = now(); _ = board.string(forType: .string); return true }
        let other = await first
        #expect(other == .taken && second == .taken)
        #expect(board.string(forType: .string) == "mine")
    }

    @Test func theSoundGoesToOnePlaceAtATime() {
        let tap = SoundTap(), sound = AVAudioPCMBuffer(pcmFormat: AudioIO.micFormat, frameCapacity: 160)!
        sound.frameLength = 160
        for i in 0..<160 { sound.int16ChannelData![0][i] = i % 2 == 0 ? 9000 : -9000 }
        #expect(!tap.took(sound))
        let heard = Heard()
        tap.lead { heard.add($0) }
        #expect(tap.took(sound) && heard.count == 160 && tap.level > 0)
        tap.lead(to: nil)
        #expect(!tap.took(sound) && heard.count == 160 && tap.level == 0)
    }

    final class Heard: @unchecked Sendable { private(set) var count = 0; func add(_ b: AVAudioPCMBuffer) { count += Int(b.frameLength) } }

    @Test func spokenWordsAreWritten() async throws {
        guard SpeechTranscriber.isAvailable, await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == "en-US" }) else { return }
        let place = FileManager.default.temporaryDirectory.appending(path: "said-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: place) }
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-o", place.path, "The build failed again on the main branch, so please revert the last commit."]
        try say.run()
        while say.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        guard let file = try? AVAudioFile(forReading: place), file.length > 0 else { return }
        let ear = Dictation(onWords: { _ in }, onFail: {})
        let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: whole)
        ear.hear(whole)
        try await ear.start(in: "en-US")
        let said = await ear.finish(within: 20).lowercased()
        #expect(said.contains("main branch") && said.contains("revert"), "\(said)")
    }

    @Test func wordsTheEngineDropsAreKept() {
        var w = Written()
        w.hear("What is on", final: false)
        w.hear("What is on today?", final: true)
        w.hear("Play some music", final: false)
        w.hear("", final: true)
        #expect(w.text == "What is on today? Play some music")
        w.hear("", final: true)
        #expect(w.text == "What is on today? Play some music" && w.loose.isEmpty)
    }
}
