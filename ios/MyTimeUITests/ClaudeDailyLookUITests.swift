import XCTest

/// Claude 担当：朝・清掃・持ち物の画面の見た目を撮る（操作はしない）
final class ClaudeDailyLookUITests: XCTestCase {
    func testCaptureDailyCenters() {
        for route in ["morning", "cleaning", "belongings"] {
            let app = XCUIApplication()
            app.launchArguments = ["-inMemory", "-v4Fixture", "-resetTestPreferences", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-route", route]
            let title = ["morning": "朝", "cleaning": "清掃", "belongings": "持ち物センター"][route]!
            // 起動の間合いで行き先が開かないことがあるので、1回だけ起動し直す
            for _ in 0..<2 {
                app.launch()
                if app.navigationBars[title].waitForExistence(timeout: 10) { break }
                app.terminate()
            }
            sleep(2)
            shot(app, "\(route)-1")
            app.swipeUp(); sleep(1); shot(app, "\(route)-2")
            app.swipeUp(); sleep(1); shot(app, "\(route)-3")
            app.terminate()
        }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
