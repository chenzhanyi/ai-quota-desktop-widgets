import XCTest

final class PhoneUITests: XCTestCase {
    @MainActor
    func testRemoteCapsule() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        func find(_ id: String) -> XCUIElement {
            let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 15), "Missing \(id)")
            return element
        }

        func tab(_ title: String) {
            let item = app.tabBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10))
            item.tap()
        }

        func capture(_ name: String) {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }

        let input = find("invite-input")
        capture("01-pairing")
        // Issue the short-lived code only once the simulator has booted and the app is ready.
        let (data, response) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:18710/invite")!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let invite = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(invite.hasPrefix("http://127.0.0.1:18709/app?"))
        input.tap()
        input.typeText(invite)
        find("invite-next").tap()
        find("invite-confirm").tap()

        let row = find("chat-session-reminders")
        capture("02-conversations")
        row.tap()
        _ = find("chat-message-1")
        let composer = find("chat-input")
        composer.tap()
        composer.typeText("Status")
        find("chat-send").tap()
        let reply = find("chat-message-3")
        XCTAssertTrue(reply.label.contains("同步正常") || (reply.value as? String)?.contains("同步正常") == true)

        // Reopen without the keyboard and verify the Mac's answer is still in the transcript.
        app.navigationBars.buttons.firstMatch.tap()
        find("chat-session-reminders").tap()
        _ = find("chat-message-3")
        capture("03-conversation")
        app.navigationBars.buttons.firstMatch.tap()

        tab("提醒")
        let choice = find("answer-option-0-0")
        XCTAssertFalse(find("submit-answer").isEnabled)
        choice.tap()
        let submit = find("submit-answer")
        XCTAssertTrue(submit.isEnabled)
        capture("04-question")
        submit.tap()
        _ = find("empty-reminders")

        tab("額度")
        _ = find("quota-codex-0")
        XCTAssertTrue(find("quota-status-deepseek").label.contains("權限不足"))
        XCTAssertFalse(app.staticTexts["quota-deepseek-0"].exists)
        capture("05-quota")
        tab("設定")
        let unpair = find("unpair")
        capture("06-settings")
        unpair.tap()
        let confirm = app.buttons["確認解除"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        _ = find("invite-input")
    }
}
