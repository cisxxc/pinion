import XCTest

/// Taps through Pinion while scripts/tour.sh records the screen. These aren't tests of anything.
@MainActor final class Tour: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "io.github.cisxxc.pinion")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws { continueAfterFailure = false }

    private func open(_ arguments: String...) {
        app.launchArguments = ["--tour"] + arguments
        app.launch()
    }

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// The recording is cut to what's between these.
    private func mark(_ what: String) { print("tour \(what) \(Date().timeIntervalSince1970)") }

    private func tap(_ element: XCUIElement, then seconds: Double = 0.9) {
        XCTAssert(element.waitForExistence(timeout: 15), "\(element) isn't there")
        element.tap()
        pause(seconds)
    }

    func testAllowNotifications() {
        open("--filled", "--ask", "library")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 15) { allow.tap() }
        pause(4)
    }

    func testOnboarding() {
        open()
        XCTAssert(app.staticTexts["Add your certificate"].waitForExistence(timeout: 20))
        pause(1)
        mark("start")
        pause(1.2)
        tap(app.staticTexts["Add your certificate"], then: 1.3)
        tap(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Certificate'")).firstMatch)
        tap(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Profile'")).firstMatch)
        let password = app.secureTextFields.firstMatch
        tap(password, then: 0.8)
        password.typeText("wings")
        pause(0.5)
        tap(app.navigationBars.buttons["Add"], then: 1.6)
        tap(app.navigationBars.buttons["Add App"], then: 2.6)
        app.swipeUp()
        pause(1.6)
        mark("end")
    }

    func testUpdate() {
        open("--filled", "update")
        XCTAssert(app.staticTexts["Reader"].firstMatch.waitForExistence(timeout: 30))
        pause(3)
        mark("start")
        pause(1)
        XCUIDevice.shared.press(.home)
        // The page with the usual apps, as the next one has the app that runs this.
        springboard.swipeRight()
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'available'")).firstMatch
        if !banner.waitForExistence(timeout: 30) {
            print(springboard.debugDescription)
            XCTFail("no notification")
        }
        pause(1.8)
        banner.tap()
        pause(1.8)
        tap(app.buttons["Update"].firstMatch, then: 0.5)
        XCTAssert(app.staticTexts["Sign App"].waitForExistence(timeout: 30), "it wasn't downloaded")
        pause(2.6)
        mark("end")
    }

    func testAppearance() {
        open("--filled", "library")
        XCTAssert(app.staticTexts["Reader"].firstMatch.waitForExistence(timeout: 30))
        pause(3)
        mark("start")
        pause(0.8)
        tap(app.tabBars.buttons["Settings"])
        tap(app.staticTexts["Appearance"])
        tap(app.buttons["Pink"], then: 0.7)
        tap(app.buttons["Teal"], then: 0.7)
        tap(app.buttons["Lavender"], then: 0.8)
        tap(app.buttons["Dark"], then: 1.2)
        tap(app.tabBars.buttons["Library"], then: 1.8)
        mark("end")
        tap(app.tabBars.buttons["Settings"])
        tap(app.buttons["Automatic"])
    }
}
