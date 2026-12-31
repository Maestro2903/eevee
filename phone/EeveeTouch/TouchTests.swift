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
        press("Clear all")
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

    func testEverySetting() {
        openSidebar(); press("Settings")
        has("MacBook Air"); see("settings 1")
        for page in ["Character", "Spending", "Privacy", "MacBook Air"] {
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
