import XCTest

final class StoreShotsUITests: XCTestCase {
    private let languages = [("zh-Hans", "zh_CN"), ("en", "en_US"), ("zh-Hant", "zh_TW"), ("ja", "ja_JP"), ("de", "de_DE"), ("it", "it_IT"), ("fr", "fr_FR"), ("es", "es_ES")]
    private let pages = [
        ("1-sound-review", ["-sound-review"], "soundReviewDetail"),
        ("2-room-check", ["-room-result"], "roomCheckResult"),
        ("3-tonight", [String](), "startButton"),
        ("4-recording", ["-recording"], "stopButton"),
        ("5-result", ["-night"], "nightScore"),
        ("6-factors", ["-factors"], "factorsPage"),
        ("7-share", ["-share"], "shareCard"),
        ("8-premium", ["-paywall"], "paywallPage")
    ]

    override func setUp() { continueAfterFailure = false; executionTimeAllowance = 1800 }

    func testStoreScreenshots() throws {
        for (language, locale) in languages {
            for (shot, arguments, identifier) in pages {
                let app = XCUIApplication()
                app.launchArguments = ["-demo-night", "-paid-mode", "-skip-first-paywall", "-AppleLanguages", "(\(language))", "-AppleLocale", locale] + arguments
                app.launch()
                if shot == "1-sound-review" {
                    tap("listenSoundReview", in: app)
                    XCTAssertTrue(app.buttons["excludeSoundReview"].waitForExistence(timeout: 6))
                    for number in 1...3 {
                        let waveform = app.buttons["reviewSampleWithWaveform_\(number)"]
                        XCTAssertTrue(waveform.waitForExistence(timeout: 15), "\(language) sample \(number)")
                    }
                    let firstSample = app.buttons["reviewSampleWithWaveform_1"]
                    if !firstSample.isSelected { firstSample.tap() }
                    XCTAssertTrue(firstSample.isSelected, language)
                    if language == "en" {
                        XCTAssertEqual(app.buttons["reviewPlayback"].label, "Playing sample 1")
                    }
                }
                if shot == "2-room-check" {
                    tap("measureRoomA", in: app)
                    tap("measureRoomB", in: app)
                    let difference = app.staticTexts["roomDecibels"]
                    XCTAssertTrue(difference.waitForExistence(timeout: 6))
                    XCTAssertTrue(difference.label.contains("14"), difference.label)
                    let details = app.staticTexts["roomMeasurementDetails"]
                    XCTAssertTrue(details.exists, language)
                    let variation = details.label.replacingOccurrences(of: ",", with: ".")
                    XCTAssertTrue(variation.contains("0.6") && variation.contains("0.9"), details.label)
                    XCTAssertTrue(element("roomMeasurementTips", in: app).exists, language)
                    XCTAssertTrue(element("roomPreviousMeasurement", in: app).exists, language)
                    XCTAssertTrue(app.buttons["shareRoomResult"].exists)
                }
                XCTAssertTrue(element(identifier, in: app).waitForExistence(timeout: 12), "\(language) \(shot)")
                try attach(app, named: "store-\(language)-\(shot)")
                app.terminate()
            }
        }
    }

    func testReviewDemo() {
        let flow: [([String], String)] = [
            ([], "startButton"), (["-recording"], "stopButton"), (["-night"], "nightScore"),
            (["-sound-review"], "reviewGroup"), (["-room-result"], "measureRoomA"), (["-share"], "shareCard")
        ]
        for (arguments, identifier) in flow {
            let app = XCUIApplication()
            app.launchArguments = ["-demo-night", "-skip-first-paywall", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
            app.launch()
            XCTAssertTrue(element(identifier, in: app).waitForExistence(timeout: 15), identifier)
            sleep(2)
            if identifier == "reviewGroup" {
                tap("listenSoundReview", in: app)
                let sample = app.buttons["reviewSampleWithWaveform_1"]
                XCTAssertTrue(sample.waitForExistence(timeout: 15))
                sample.tap()
                sleep(3)
                tap("excludeSoundReview", in: app)
                XCTAssertTrue(app.buttons["undoSoundReview"].waitForExistence(timeout: 8))
                sleep(2)
                tap("undoSoundReview", in: app)
                sleep(2)
            }
            if identifier == "measureRoomA" {
                tap("measureRoomA", in: app)
                tap("measureRoomB", in: app)
                XCTAssertTrue(app.staticTexts["roomDecibels"].waitForExistence(timeout: 8))
                sleep(3)
            }
            app.terminate()
        }
    }

    func testSoundReviewExcludesThenUndoesTheGroupFromHome() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-night", "-sound-review", "-skip-first-paywall", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let review = app.staticTexts["reviewGroup"]
        XCTAssertTrue(review.waitForExistence(timeout: 12))
        let count = review.label
        tap("listenSoundReview", in: app)
        tap("excludeSoundReview", in: app)
        XCTAssertTrue(app.buttons["undoSoundReview"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["listenSoundReview"].exists)
        tap("undoSoundReview", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 12))
        XCTAssertEqual(review.label, count)
    }

    func testFreeRecordingAndExistingRecords() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-fresh", "-skip-first-paywall", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let start = app.buttons["startButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let stop = element("stopButton", in: app)
        XCTAssertTrue(stop.waitForExistence(timeout: 6))
        stop.press(forDuration: 0.8)
        let score = app.staticTexts["nightScore"]
        XCTAssertTrue(score.waitForExistence(timeout: 8))
        let before = score.label
        let notMe = app.buttons["notMe_0"]
        XCTAssertTrue(notMe.waitForExistence(timeout: 5))
        notMe.tap()
        XCTAssertNotEqual(score.label, before)
        try attach(app, named: "flow-result-excluded")

        let factor = app.buttons["factor_0"]
        for _ in 0..<3 where !factor.isHittable { app.swipeUp() }
        XCTAssertTrue(factor.isHittable)
        factor.tap()
        XCTAssertTrue(factor.isSelected)
        app.tabBars.buttons["因素"].tap()
        XCTAssertTrue(element("factorsPage", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["unlockFactors"].exists)
        app.tabBars.buttons["设置"].tap()
        for identifier in ["fullAudioSetting", "autoEndSetting", "exportSetting", "helpSetting", "purchaseSetting"] {
            XCTAssertTrue(element(identifier, in: app).waitForExistence(timeout: 5), identifier)
        }

        app.terminate()
        app.launchArguments = ["-demo-night", "-free-demo", "-night", "-skip-first-paywall", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.staticTexts["nightScore"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["playClip_0"].exists)
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(element("historyPage", in: app).waitForExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(element("exportSetting", in: app).exists)
        app.buttons["purchaseSetting"].tap()
        XCTAssertTrue(app.buttons["restorePurchases"].waitForExistence(timeout: 5))
    }

    func testFirstOfferCanBeDismissedAndIsShownOnce() {
        let app = XCUIApplication()
        app.launchEnvironment["SNORELOG_UI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-uitest-fresh", "-show-first-paywall", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["continueFree"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["closePaywall"].exists)
        XCTAssertFalse(app.buttons["trialPurchase"].exists)
        app.buttons["continueFree"].tap()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["continueFree"].exists)
    }

    func testLegacyInstallSkipsFirstOffer() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-fresh", "-show-first-paywall", "-legacy-install"]
        app.launch()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["closePaywall"].exists)
    }

    func testPreviewIsPerFeatureAndRecordingLimitGoesStraightToPaywall() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-night", "-free-demo", "-skip-first-paywall", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        app.buttons["startButton"].tap()
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["closePaywall"].tap()

        app.tabBars.buttons["Factors"].tap()
        let factors = app.buttons["unlockFactors"]
        XCTAssertTrue(factors.waitForExistence(timeout: 5))
        factors.tap()
        let confirm = app.alerts.firstMatch.buttons["Continue"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Alcohol"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Tonight"].tap()
        app.tabBars.buttons["Factors"].tap()
        XCTAssertTrue(factors.waitForExistence(timeout: 5))
        factors.tap()
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5))
        app.buttons["closePaywall"].tap()

        app.tabBars.buttons["Settings"].tap()
        let export = app.buttons["exportSetting"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        app.alerts.firstMatch.buttons["Cancel"].tap()
        export.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    }

    func testSixthRecordingGoesStraightToPaywall() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-night", "-free-demo", "-five-nights", "-skip-first-paywall"]
        app.launch()
        let start = app.buttons["startButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testPurchasedInstallSkipsFirstOffer() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-night", "-show-first-paywall"]
        app.launch()
        XCTAssertTrue(app.buttons["startButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["closePaywall"].exists)
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tap(_ id: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 12), id, file: file, line: line)
        button.tap()
    }

    private func attach(_ app: XCUIApplication, named name: String) throws {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let paths = ProcessInfo.processInfo.environment
        if let path = paths["SHOTS_DIR"] ?? paths["TEST_RUNNER_SHOTS_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }
}
