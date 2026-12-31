import XCTest

/// Walks the main screens on demo data (Jo training Ryan and Sam) and saves a screenshot
/// of each. CI sets SCREENSHOT_DIR (via TEST_RUNNER_SCREENSHOT_DIR) and publishes the PNGs.
final class ScreenshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The simulator's keyboard shows a one-time "slide to type" tip that covers the screen.
    private func dismissKeyboardTip(_ app: XCUIApplication) {
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) { tip.tap() }
    }

    /// Form rows are only created once on screen, so scroll until the row shows up.
    private func tapRow(_ label: String, in app: XCUIApplication) {
        let row = app.buttons[label].firstMatch
        // Rows can sit behind the pinned Start workout bar; scroll them clear of it first.
        let bar = app.buttons.matching(identifier: "Start workout").firstMatch
        func underBar() -> Bool { bar.exists && row.frame.maxY > bar.frame.minY - 12 }
        var tries = 0
        while (!(row.exists && row.isHittable) || underBar()) && tries < 5 {
            app.swipeUp()
            tries += 1
        }
        row.tap()
    }

    func testMainScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-today", "2026-12-10"]
        app.launch()

        let write = app.buttons["Home start"]
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        sleep(1)
        snap("01-today")

        // Write Jo's workout and read it.
        write.tap()
        let editor = app.textViews["Workout text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        dismissKeyboardTip(app)
        editor.typeText("Wall squat warmup\nSmith Squat 3x10\nRDL\ncopenhagens\nHip thrust")
        snap("02-write")
        tapVisible("Read it", in: app)
        // The first time, it asks before sending workouts to the AI.
        let allow = app.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        // The gold button style can show up twice to the test; tap the one on screen.
        let start = app.buttons.matching(identifier: "Start workout").firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        sleep(1)
        snap("03-check-it")

        // Do it for Ryan and Sam instead of Jo.
        tapRow("Me", in: app)
        tapRow("Ryan", in: app)
        tapRow("Sam", in: app)
        tapVisible("Start workout", in: app)

        let addSquat = app.buttons["Add set Smith Squat"]
        XCTAssertTrue(addSquat.waitForExistence(timeout: 10))
        sleep(1)
        snap("04-workout")
        XCTAssertTrue(app.buttons["Delete Smith Squat"].firstMatch.exists, "Each exercise has a delete button")

        addSquat.tap()
        addSquat.tap()
        XCTAssertTrue(app.buttons["Remove set 1 Smith Squat"].firstMatch.exists, "Each set has a remove button")
        let tick = app.buttons["Tick set 1 Smith Squat"].firstMatch
        XCTAssertTrue(tick.exists, "Each set has a green tick")
        if tick.isHittable { tick.tap() }
        // A weight key swaps the weight keys for reps keys (one row at a time).
        let weightKey = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Weight ' AND identifier ENDSWITH 'Smith Squat'")).firstMatch
        if weightKey.exists && weightKey.isHittable {
            weightKey.tap()
            let repsKey = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Reps ' AND identifier ENDSWITH 'Smith Squat'")).firstMatch
            XCTAssertTrue(repsKey.waitForExistence(timeout: 3), "Picking a weight shows the reps keys")
            XCTAssertFalse(weightKey.exists, "The reps keys take the weight keys' place")
        }
        sleep(1)
        snap("05-logging")

        // Next saves the sets as they're filled in and moves on to the next exercise.
        tapVisible("Next Smith Squat", in: app)
        sleep(1)
        snap("05b-next-exercise")

        app.buttons["Sam"].firstMatch.tap()
        sleep(1)
        snap("06-sams-sets")

        // Leave the workout for another tab: the Resume bar brings it back.
        app.tabBars.buttons["Progress"].tap()
        let resume = app.buttons["Resume workout"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 5), "Resume bar shows on other tabs")
        sleep(1)
        snap("06a-resume-bar")
        resume.tap()
        XCTAssertTrue(app.buttons["Finish workout"].firstMatch.waitForExistence(timeout: 5))

        // Finish: the summary shows what was done; Log it goes back to Home.
        let finish = app.buttons["Finish workout"].firstMatch
        for _ in 0..<10 where !(finish.exists && finish.isHittable) { app.swipeUp() }
        finish.tap()
        let logIt = app.buttons["Log it"].firstMatch
        XCTAssertTrue(logIt.waitForExistence(timeout: 10))
        sleep(1)
        snap("06b-summary")
        logIt.tap()
        XCTAssertTrue(app.buttons["Home start"].firstMatch.waitForExistence(timeout: 10))

        // An empty workout, built as it goes: type an exercise into the box. A name close to one
        // already in the list asks whether it's the same exercise or a new one.
        app.buttons["Start empty workout"].firstMatch.tap()
        let startEmpty = app.buttons["Start empty"].firstMatch // Jo trains people, so says who first
        XCTAssertTrue(startEmpty.waitForExistence(timeout: 5))
        startEmpty.tap()
        let box = app.textFields["Add exercise field"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        box.tap()
        box.typeText("copenhagen hold\n")
        let same = app.buttons["Same as Copenhagen Plank"].firstMatch
        XCTAssertTrue(same.waitForExistence(timeout: 5), "a close name asks whether it's the same exercise")
        sleep(1)
        snap("06c-same-or-new")
        same.tap()
        XCTAssertTrue(app.buttons["Delete Copenhagen Plank"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        snap("06d-empty-workout")

        // Progress: Ryan's lifts.
        app.tabBars.buttons["Progress"].tap()
        XCTAssertTrue(app.navigationBars["Progress"].waitForExistence(timeout: 5))
        // Other tabs stay alive, so Today's own "Show Ryan" also matches: tap the visible one.
        tapVisible("Show Ryan", in: app)
        // Today's open workout also says "Smith Squat", so wait for the visible one.
        let squat = visibleText("Smith Squat", in: app)
        XCTAssertNotNil(squat)
        sleep(1)
        snap("07-progress")

        squat?.tap()
        XCTAssertTrue(app.navigationBars["Smith Squat"].waitForExistence(timeout: 5))
        sleep(2)
        snap("08-exercise-progress")

        app.tabBars.buttons["Workouts"].tap()
        sleep(1)
        snap("09-workouts")

        // The exercise list, grouped by body part.
        tapVisible("Exercise list", in: app)
        XCTAssertTrue(app.navigationBars["Exercises"].waitForExistence(timeout: 5))
        sleep(1)
        snap("11-exercises")
        app.navigationBars["Exercises"].buttons.element(boundBy: 0).tap()

        app.tabBars.buttons["People"].tap()
        sleep(1)
        snap("10-people")
    }

    override func tearDown() {
        // Keep a picture of the screen when a step fails, so CI shows what went wrong.
        if let run = testRun, run.failureCount > 0 {
            snap("zz-failed")
            // CI's log keeps lines starting with DBG: list what's on screen.
            let app = XCUIApplication()
            for b in app.buttons.allElementsBoundByIndex.prefix(60) {
                print("DBG button id=\(b.identifier) label=\(b.label) hittable=\(b.isHittable) enabled=\(b.isEnabled)")
            }
            for t in app.staticTexts.allElementsBoundByIndex.prefix(40) { print("DBG text \(t.label)") }
        }
    }

    /// Taps the first on-screen button with this label, waiting up to 3 seconds for one.
    private func tapVisible(_ label: String, in app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let b = app.buttons.matching(identifier: label).allElementsBoundByIndex.first(where: { $0.isHittable }) {
                b.tap()
                return
            }
            usleep(200_000)
        }
    }

    /// The first on-screen text with this label, waiting up to 5 seconds for one.
    private func visibleText(_ label: String, in app: XCUIApplication) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let t = app.staticTexts.matching(identifier: label).allElementsBoundByIndex.first(where: { $0.isHittable }) {
                return t
            }
            usleep(200_000)
        }
        return nil
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
