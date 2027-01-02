import XCTest

class Touching: XCTestCase {
    var app: XCUIApplication!
    var asks: String { "1" }

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["EEVEE_DEMO"] = asks
        app.launchArguments += ["-wake", "0", "-standalone", "NO", "-locksFiles", "NO", "-islandShows", "0", "-look", ProcessInfo.processInfo.environment["LOOK"] ?? "2", "-UIAnimationDragCoefficient", "1"]
        app.launch()
        XCTAssertTrue(app.buttons["Chats and settings"].waitForExistence(timeout: 20))
    }

    func see(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        (shot.name, shot.lifetime) = (name, .keepAlways)
        add(shot)
    }

    func press(_ name: String, _ line: UInt = #line) {
        let found = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ","))
        let until = Date.now.addingTimeInterval(5)
        repeat { if let b = found.allElementsBoundByIndex.first(where: \.isHittable) { b.tap(); return }; usleep(150_000) } while Date.now < until
        XCTFail("No button \(name)", line: line)
    }

    func has(_ text: String, within: Double = 5, _ line: UInt = #line) {
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: within), "Not on screen: \(text)", line: line)
    }

    func hasNot(_ text: String, _ line: UInt = #line) {
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 1.2), "Shouldn’t be on screen: \(text)", line: line)
    }

    func openSidebar() { press("Chats and settings"); XCTAssertTrue(app.buttons["New chat"].firstMatch.waitForExistence(timeout: 3)); usleep(500_000) }

    func swipeAway(from y: CGFloat) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: y)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: y))
        from.press(forDuration: 0.02, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        usleep(700_000)
    }
}

final class ChatTouch: Touching {
    func testSwipingTheSidebarAwayPressesNothing() {
        for y in stride(from: 0.14, through: 0.86, by: 0.09) {
            openSidebar()
            swipeAway(from: y)
            XCTAssertTrue(app.textFields["Ask anything"].firstMatch.isHittable || app.textViews["Ask anything"].firstMatch.isHittable, "Something opened from \(y)")
            hasNot("Question 16 of chat")
            XCTAssertFalse(app.navigationBars.firstMatch.exists, "A page opened from \(y)")
        }
        see("after swipes")
    }

    func testChatsOpenAtTheirEnd() {
        openSidebar()
        see("sidebar")
        press("Chat number 3")
        has("Answer 16 of chat 3")
        usleep(600_000)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Answer 16 of chat 3'")).firstMatch.isHittable)
        see("old chat")
        openSidebar()
        app.swipeUp(velocity: .slow)
        press("Chat number 5")
        has("Answer 16 of chat 5")
        openSidebar()
        app.swipeUp(velocity: .slow)
        press("Chat number 7")
        has("Answer 16 of chat 7")
        openSidebar()
        press("New chat")
        hasNot("of chat 7")
        see("new chat")
    }

    func testEarlierMessagesComeWithoutAJump() throws {
        openSidebar()
        press("Chat number 4")
        has("Answer 120 of chat 4")
        usleep(600_000)
        func top() throws -> Int? {
            var seen: [Int] = []
            let screen = app.frame
            func look(_ one: XCUIElementSnapshot) {
                if one.label.hasPrefix("You: Question "), one.label.hasSuffix(" of chat 4"), one.frame.midY > 120, one.frame.midY < screen.height - 160, let n = Int(one.label.split(separator: " ")[2]) { seen.append(n) }
                one.children.forEach(look)
            }
            look(try app.snapshot())
            return seen.min()
        }
        var before = try XCTUnwrap(try top())
        for _ in 0..<60 where before > 1 {
            app.swipeDown(velocity: .fast)
            usleep(300_000)
            guard let now = try top() else { continue }
            XCTAssertLessThan(before - now, 30, "It jumped from \(before) to \(now)")
            before = now
        }
        XCTAssertEqual(before, 1)
    }

    func testDeletingAChatAsksFirst() {
        openSidebar()
        app.buttons["Chat number 1"].firstMatch.press(forDuration: 1)
        press("Delete")
        see("delete one")
        XCTAssertTrue(app.buttons["Delete chat"].waitForExistence(timeout: 3))
        press("Delete chat")
        usleep(800_000)
        XCTAssertFalse(app.buttons["Chat number 1"].exists)
        XCTAssertTrue(app.buttons["Chat number 2"].exists)
    }

    func testClearsEveryChat() {
        openSidebar()
        press("Delete all")
        see("clear all")
        press("Delete all chats")
        openSidebar()
        XCTAssertFalse(app.buttons["Chat number 3"].waitForExistence(timeout: 1))
        see("cleared")
    }

    func testStoppingWhatItsDoing() {
        app.descendants(matching: .any)["Ask anything"].firstMatch.tap()
        app.typeText("a long job")
        press("Send")
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5)); usleep(600_000)
        see("busy")
        XCTAssertTrue(app.buttons["Stop Compare three laptops"].firstMatch.waitForExistence(timeout: 5)); usleep(1_800_000)
        see("busy later")
        app.descendants(matching: .any)["Ask anything"].firstMatch.tap()
        app.typeText("wait")
        XCTAssertTrue(app.buttons["Send"].exists && app.buttons["Stop"].exists, "Typing hid Stop")
        see("busy typing")
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        press("Stop")
        XCTAssertTrue(app.buttons["Talk to Eevee"].firstMatch.waitForExistence(timeout: 3))
        press("Stop Compare three laptops")
        usleep(900_000)
        XCTAssertFalse(app.buttons["Stop Compare three laptops"].exists)
        see("stopped")
    }

    func testDictatingIntoTheBox() {
        XCTAssertTrue(app.buttons["Dictate"].exists && app.buttons["Talk to Eevee"].firstMatch.exists)
        press("Dictate")
        usleep(1_300_000)
        see("dictating")
        press("Cancel dictation")
        XCTAssertTrue(app.buttons["Talk to Eevee"].firstMatch.waitForExistence(timeout: 3), "Cancel left words behind")
        press("Dictate")
        usleep(2_600_000)
        press("Stop dictating")
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 3) && app.buttons["Dictate"].exists)
        see("dictated")
        press("Send")
        has("You said: Remind me to call the bank tomorrow")
        press("Dictate")
        usleep(2_600_000)
        press("Send")
        usleep(1_500_000)
        see("sent by voice")
        XCTAssertFalse(app.buttons["Cancel dictation"].exists)
    }

    private func write(_ words: String) {
        app.descendants(matching: .any)["Ask anything"].firstMatch.tap()
        app.typeText(words)
        press("Send")
    }

    func testWhatWasNotSentCanBeSentAgain() {
        write("From the tunnel")
        XCTAssertTrue(app.buttons["Not sent. Try again"].waitForExistence(timeout: 5)); usleep(500_000)
        has("You: From the tunnel"); see("not sent")
        press("Not sent. Try again")
        has("You said: From the tunnel"); see("sent after all")
        XCTAssertFalse(app.buttons["Not sent. Try again"].exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'You: From the tunnel'")).count, 1)
    }

    func testAnAnswerThatFailedCanBeAskedAgain() {
        write("Is there credit")
        has("Your Claude account is out of credit"); usleep(500_000); see("no credit")
        XCTAssertTrue(app.buttons["Add credit"].isHittable)
        sleep(6)
        has("Your Claude account is out of credit")
        press("Try again")
        has("Eevee: It works again")
        hasNot("out of credit")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'You: Is there credit'")).count, 1)
        see("answered after all")
    }

    func testTheWholeBoxTakesTyping() {
        let box = app.descendants(matching: .any)["Ask anything"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        let frame = box.frame
        for (dx, dy) in [(0.5, -9.0), (0.9, 9.0), (0.1, 0.0)] {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.minX + frame.width * dx, dy: frame.midY + dy)).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "No keyboard after a tap at \(dx), \(dy)")
            app.typeText("hi ")
            app.swipeDown(velocity: .fast)
        }
        press("Send")
        has("You said: hi")
        see("sent")
    }
}

final class PageTouch: Touching {
    func testTheAttachMenu() {
        press("Add a photo or file")
        for name in ["Camera", "Photos", "Files on this iPhone", "Your Mac’s files"] { XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 3), name) }
        see("attach")
        press("Your Mac’s files")
        has("Desktop")
        see("files")
        app.staticTexts["Desktop"].firstMatch.tap()
        has("File 3.txt")
        see("folder")
    }

    func testMusic() {
        press("Previous"); has("Outro")
        press("Next"); has("Wait")
        press("Pause"); XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 3))
        see("home with music")
        openSidebar(); press("Music")
        press("On this iPhone"); press("On your Mac")
        press("Shuffle"); press("Repeat"); press("Play"); press("Next"); press("Previous")
        see("music")
    }
}

final class SettingTouch: Touching {
    override var asks: String { "card" }

    func testMailAndWhatWaits() {
        XCTAssertEqual(app.buttons["Chats and settings"].value as? String, "One thing is waiting for you")
        openSidebar(); press("Mail")
        has("Subject 1"); see("mail")
        app.staticTexts["Subject 1"].firstMatch.tap()
        has("The whole email."); see("letter")
        press("Mail"); press("Done"); usleep(700_000)
        press("Waiting for you")
        has("Send this email?"); see("waiting")
        press("Send")
        has("All done", within: 8)
    }

    func testRoutines() {
        openSidebar(); press("Routines")
        has("Ideas"); see("routines empty")
        press("Morning briefing")
        has("What should Eevee do?"); see("routine editor")
        press("Repeat"); press("Custom"); press("Friday"); usleep(500_000); see("routine days")
        press("Save")
        has("Every day at 8:00 AM")
        press("Morning briefing"); has("Next "); press("Run now")
        has("You have tea with Asha at four"); see("routine found")
        press("Delete"); usleep(400_000); press("Delete")
        has("Ideas", within: 8)
        let box = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Every Friday at 5, sum up my week'")).firstMatch
        box.tap(); box.typeText("Every friday at 5 sum up my week"); see("routine words"); press("Create")
        has("New routine"); has("Custom"); see("routine drafted"); press("Cancel"); usleep(700_000)
        press("New routine"); has("New routine"); press("Cancel")
        press("Done")
    }

    func testEverySetting() {
        openSidebar(); press("Settings")
        has("MacBook Air"); see("settings 1")
        for page in ["Character", "Usage", "Privacy", "MacBook Air"] {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", page)).firstMatch
            for _ in 0..<8 where !row.isHittable { app.swipeUp(velocity: .slow) }
            for _ in 0..<8 where !row.isHittable { app.swipeDown(velocity: .slow) }
            row.tap(); usleep(700_000); see(page)
            app.navigationBars.buttons.firstMatch.tap(); usleep(500_000)
        }
        for _ in 0..<3 { app.swipeDown(velocity: .slow) }
        for i in 0..<5 {
            for s in app.switches.allElementsBoundByIndex where s.isHittable && s.isEnabled && !s.label.isEmpty && s.frame.minY > 190 && s.frame.maxY < app.frame.maxY - 60 {
                let was = s.value as? String, name = s.label
                s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); usleep(250_000)
                XCTAssertNotEqual(s.value as? String, was, "\(name) didn’t switch")
                s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); usleep(250_000)
                XCTAssertEqual(s.value as? String, was, "\(name) didn’t switch back")
            }
            see("settings \(i + 2)")
            app.swipeUp(velocity: .slow)
        }
    }
}

final class AwayCardTouch: Touching {
    override var asks: String { "away-card" }

    func testCancellingWhileTheMacIsAway() {
        sleep(4)
        let label = app.staticTexts.matching(NSPredicate(format: "label IN {'Mac asleep', 'On its own'}")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5)); see("status")
        XCTAssertEqual(label.frame.midX, app.frame.midX, accuracy: 9, "The label isn’t in the middle")
        openSidebar(); press("Waiting for you")
        has("Your Mac has to be awake"); see("waiting away")
        XCTAssertFalse(app.buttons["Send"].firstMatch.isEnabled)
        press("Cancel")
        has("All done"); see("cancelled away")
    }
}

final class AwayTouch: Touching {
    override var asks: String { "away" }

    func testMusicWhileTheMacIsAway() {
        sleep(3)
        openSidebar()
        press("Music")
        XCTAssertTrue(app.buttons["Open Spotify"].waitForExistence(timeout: 4))
        usleep(600_000)
        see("music away")
        XCTAssertFalse(app.buttons["Pause"].exists || app.buttons["Shuffle"].exists, "The Mac’s player shows while the Mac is away")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Midnight")
        usleep(600_000)
        see("music away search")
        XCTAssertTrue(app.buttons["Find “Midnight” in Spotify"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Find “Midnight” in Spotify"].isHittable)
        app.buttons["Find “Midnight” in Spotify"].tap()
        has("Spotify isn’t on this iPhone")
        press("Dismiss")
        usleep(700_000)
        hasNot("Spotify isn’t on this iPhone")
    }
}

final class LeavingTouch: Touching {
    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment = ["EEVEE_DEMO": "away", "EEVEE_LEAVES": "14"]
        app.launchArguments += ["-wake", "0", "-standalone", "NO", "-locksFiles", "NO", "-islandShows", "0", "-look", "2"]
        app.launch()
        XCTAssertTrue(app.buttons["Chats and settings"].waitForExistence(timeout: 20))
    }

    func testFilesWhenTheMacGoesAway() {
        openSidebar()
        press("Files")
        has("Desktop")
        see("files here")
        has("Your Mac is away", within: 20)
        usleep(500_000)
        see("files away")
        XCTAssertFalse(app.staticTexts["Desktop"].exists, "The folders show under the message")
    }
}

final class AloneRoutinesTouch: Touching {
    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment = ["EEVEE_DEMO": "away", "EEVEE_LEAVES": "1", "EEVEE_ROUTINES": "alone"]
        app.launchArguments += ["-wake", "0", "-standalone", "NO", "-islandShows", "0", "-look", "2", "-reminds", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Chats and settings"].waitForExistence(timeout: 20))
    }

    func testRoutinesWithoutTheMac() {
        usleep(1_500_000)
        openSidebar(); press("Routines")
        has("Ideas"); see("own routines empty")
        press("Morning briefing"); has("What should Eevee do?"); press("Save")
        has("Every day at 8:00 AM"); has("Remind me here"); see("own routines")
        press("Morning briefing"); has("Next "); press("Run now")
        has("You have tea with Asha at four"); see("own routine found")
        press("Delete"); usleep(400_000); press("Delete")
        has("Ideas", within: 8)
        press("Done")
    }
}

final class VoiceTouch: Touching {
    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment = ["EEVEE_DEMO": "song", "EEVEE_ACT": "speaking"]
        app.launchArguments += ["-wake", "0", "-standalone", "NO", "-locksFiles", "NO", "-islandShows", "0", "-look", "1"]
        app.launch()
        XCTAssertTrue(app.buttons["End the conversation"].waitForExistence(timeout: 20))
        usleep(900_000)
    }

    private func places() -> [CGRect] { ["Type instead", "Mute", "Stop", "End the conversation"].map { app.buttons[$0].firstMatch.frame } }

    func testTheVoiceButtonsLineUpAndStayPut() {
        see("speaking")
        let before = places()
        XCTAssertTrue(before.allSatisfy { abs($0.midY - before[0].midY) < 1 && abs($0.width - before[0].width) < 1 }, "\(before)")
        XCTAssertTrue(before.allSatisfy { $0.width >= 44 && $0.height >= 44 } && zip(before, before.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 1 }, "\(before)")
        XCTAssertEqual(before[0].midX + before[3].midX, app.frame.width, accuracy: 2)
        XCTAssertTrue(app.buttons["Stop"].isEnabled)
        press("Stop")
        usleep(900_000)
        see("listening")
        XCTAssertFalse(app.buttons["Stop"].isEnabled)
        XCTAssertEqual(places(), before, "The buttons moved")
        press("Mute")
        usleep(600_000)
        see("muted")
        XCTAssertTrue(app.buttons["Unmute"].exists)
        press("End the conversation")
        XCTAssertTrue(app.buttons["Dictate"].waitForExistence(timeout: 4))
    }
}

final class ShareTouch: Touching {
    func testSharingFromAnotherPlace() {
        app.descendants(matching: .any)["Ask anything"].firstMatch.tap()
        app.typeText("Lunch")
        press("Send")
        has("You said: Lunch")
        usleep(800_000)
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'You said: Lunch'")).firstMatch.press(forDuration: 1.1)
        press("Share")
        let mine = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ask Eevee' OR label == 'Eevee'")).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 12), "Eevee isn’t in the share menu")
        see("share menu")
        mine.tap()
        let box = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'What should Eevee do with it?' OR label == 'What should Eevee do with it?'")).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 12), "The sheet didn’t come")
        usleep(900_000)
        see("share sheet")
        box.tap()
        box.typeText("Make it shorter")
        app.buttons["Ask Eevee"].firstMatch.tap()
        has("Make it shorter", within: 12)
        usleep(900_000)
        see("shared")
    }
}

final class ShownTouch: Touching {
    private func ask(_ words: String) {
        let box = app.textFields["Ask anything"].firstMatch.exists ? app.textFields["Ask anything"].firstMatch : app.textViews["Ask anything"].firstMatch
        box.tap()
        box.typeText(words)
        press("Send")
    }

    func testThingsShownInTheChat() {
        ask("Compare the two phones")
        has("Which matters most?")
        app.swipeDown(velocity: .fast)
        has("Two phones")
        for words in ["₹12,000", "187 g"] { XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 4), words) }
        see("shown")
        app.swipeUp()
        press("Battery")
        has("You said: Battery")
        see("chosen")
    }

    func testWatchingEeveeOnTheWeb() {
        ask("Find a flight to Kochi")
        has("Find the cheapest flight to Kochi")
        has("Reading the page"); has("flights.example"); has("Live")
        let window = app.buttons["The page Eevee is on. Watch it large"]
        XCTAssertTrue(window.waitForExistence(timeout: 6))
        for _ in 0..<40 where !window.isEnabled { usleep(150_000) }
        XCTAssertGreaterThan(window.frame.width, 250); see("web")
        press("Show the steps"); has("Opening flights.example"); see("web steps"); press("Hide the steps"); usleep(400_000)
        window.tap()
        XCTAssertTrue(app.images["The page Eevee is on"].waitForExistence(timeout: 4)); see("web large")
        press("Close"); usleep(700_000)
        press("Stop browsing")
        has("Finished")
        XCTAssertTrue(window.exists, "What it saw last stays"); see("web done")
    }

    func testACardToPlayWith() {
        ask("Make a tip calculator")
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 12) && web.staticTexts["₹440"].waitForExistence(timeout: 12))
        app.swipeDown(velocity: .slow)
        let slider = web.sliders.firstMatch
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.5)).press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5)))
        XCTAssertTrue(web.staticTexts["₹520"].waitForExistence(timeout: 4))
        see("card")
        let asks = web.buttons.firstMatch, below = app.descendants(matching: .any)["Ask anything"].firstMatch.frame.minY - 20
        for _ in 0..<4 where asks.frame.maxY > below { app.swipeUp(velocity: .slow); usleep(600_000) }
        asks.tap()
        let box = app.textFields.matching(NSPredicate(format: "value CONTAINS %@", "Is ten percent")).firstMatch, tall = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Is ten percent")).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 4) || tall.exists)
        see("asked")
    }

    func testAnOldChatHasItsCards() {
        openSidebar()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Chat number 2")).firstMatch.tap()
        has("Which matters most?")
        see("old chat")
    }
}

final class ModelTouch: Touching {
    func testSwitchingTheModelInTheChat() {
        press("Model, Haiku 5.5")
        has("This chat uses 14K of 1M tokens")
        app.swipeUp(velocity: .fast)
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.staticTexts["This chat uses 14K of 1M tokens"].waitForNonExistence(timeout: 3), "one swipe closes it")
        press("Model, Haiku 5.5")
        has("1M context, $4 in, $20 out")
        has("This chat uses 14K of 1M tokens")
        see("models")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Claude Opus 5.6")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Model, Opus 5.6"].waitForExistence(timeout: 5))
        press("Model, Opus 5.6")
        press("Effort, High")
        see("effort")
        XCTAssertTrue(app.buttons["Model, Opus 5.6 High"].waitForExistence(timeout: 5), "the box says it too")
        press("Effort, Low")
        press("Groq")
        has("131K context")
        let search = app.textFields["Find a model"]
        search.tap()
        search.typeText("sonnet")
        has("Claude, 1M context, $2 in, $10 out")
        see("found")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Claude Sonnet 5.6")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Model, Sonnet 5.6"].waitForExistence(timeout: 5))
        press("Model, Sonnet 5.6")
        press("Use for new chats too")
        press("Model, Sonnet 5.6")
        has("Claude Opus 5.6")
        XCTAssertFalse(app.buttons["Use for new chats too"].waitForExistence(timeout: 1))
        see("chosen model")
    }
}
