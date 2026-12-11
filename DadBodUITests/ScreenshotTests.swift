import XCTest

/// Walks the main screens on demo data (Alisha training Ryan and Sabrina) and saves a screenshot
/// of each. CI sets SCREENSHOT_DIR (via TEST_RUNNER_SCREENSHOT_DIR) and publishes the PNGs.
final class ScreenshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testMainScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-today", "2026-12-10"]
        app.launch()

        let write = app.buttons["Write a workout"]
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        sleep(1)
        snap("01-today")

        // Write Alisha's workout and read it.
        write.tap()
        let editor = app.textViews["Workout text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("Wall squat warmup\nSmith Squat 3x10\nRDL\ncopenhagens\nHip thrust")
        snap("02-write")
        app.buttons["Read it"].tap()

        let start = app.buttons["Start workout"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        sleep(1)
        snap("03-check-it")

        // Do it for Ryan and Sabrina instead of Alisha.
        app.buttons["Me"].tap()
        app.buttons["Ryan"].tap()
        app.buttons["Sabrina"].tap()
        if !start.isHittable { app.swipeUp() }
        start.tap()

        let addSquat = app.buttons["Add set Smith Squat"]
        XCTAssertTrue(addSquat.waitForExistence(timeout: 10))
        sleep(1)
        snap("04-workout")

        addSquat.tap()
        addSquat.tap()
        sleep(1)
        snap("05-logging")

        app.buttons["Sabrina"].firstMatch.tap()
        sleep(1)
        snap("06-sabrinas-sets")

        // Progress: Ryan's lifts.
        app.tabBars.buttons["Progress"].tap()
        XCTAssertTrue(app.navigationBars["Progress"].waitForExistence(timeout: 5))
        let showing = app.buttons["Showing"].firstMatch
        if showing.waitForExistence(timeout: 3) {
            showing.tap()
            let ryan = app.buttons["Ryan"].firstMatch
            if ryan.waitForExistence(timeout: 3) { ryan.tap() }
        }
        let squat = app.staticTexts["Smith Squat"].firstMatch
        XCTAssertTrue(squat.waitForExistence(timeout: 5))
        sleep(1)
        snap("07-progress")

        squat.tap()
        XCTAssertTrue(app.navigationBars["Smith Squat"].waitForExistence(timeout: 5))
        sleep(2)
        snap("08-exercise-progress")

        app.tabBars.buttons["Workouts"].tap()
        sleep(1)
        snap("09-workouts")

        app.tabBars.buttons["People"].tap()
        sleep(1)
        snap("10-people")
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
