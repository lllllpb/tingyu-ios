import XCTest

/// README 截图专用 UI 测试（仅由 .github/workflows/screenshots.yml 触发，不进默认 CI 方案）。
/// 需要宿主机先运行 `ios/scripts/seed-demo-data.py` 写入演示书库数据。
final class ScreenshotTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? shot.pngRepresentation.write(to: dir.appendingPathComponent(name + ".png"))
        }
    }

    func testCaptureScreenshots() {
        let app = XCUIApplication()
        app.launchArguments = ["-ts_theme", "light"]
        app.launch()

        let firstBook = app.staticTexts["三体"].firstMatch
        XCTAssertTrue(firstBook.waitForExistence(timeout: 40), "书架首屏未出现演示书籍《三体》：\n\(app.debugDescription)")
        sleep(2)
        shoot("01-shelf-light")

        // 切到「书库」tab
        let libraryTab = app.buttons["书库"].firstMatch
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 10), "未找到书库底栏按钮")
        libraryTab.tap()
        sleep(1)
        shoot("02-library")

        let shelfTab = app.buttons["书架"].firstMatch
        XCTAssertTrue(shelfTab.waitForExistence(timeout: 5), "未找到书架底栏按钮")
        shelfTab.tap()
        sleep(1)

        // 进入《三体》详情页
        let card = app.buttons["book-s1|d1"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "未找到《三体》书籍卡片：\n\(app.debugDescription)")
        card.tap()
        let resume = app.buttons.matching(NSPredicate(format: "label CONTAINS '继续播放'")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 20), "书籍详情页未加载：\n\(app.debugDescription)")
        let chapterHeader = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '章节 ('")).firstMatch
        XCTAssertTrue(chapterHeader.waitForExistence(timeout: 10), "详情页章节数未出现")
        sleep(2)
        shoot("03-detail")

        // 深色模式书架
        app.terminate()
        app.launchArguments = ["-ts_theme", "dark"]
        app.launch()
        XCTAssertTrue(app.staticTexts["三体"].firstMatch.waitForExistence(timeout: 30), "深色模式书架未加载：\n\(app.debugDescription)")
        sleep(2)
        shoot("04-shelf-dark")
    }
}
