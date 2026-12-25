import XCTest

extension XCUIApplication {
    /// The name, the speaker and the menu leave when somebody starts to read,
    /// and a tap on the photograph brings them back.
    func bringTheTop(file: StaticString = #filePath, line: UInt = #line) {
        let menu = buttons["Menu"].firstMatch
        for _ in 0..<3 where !(menu.exists && menu.isHittable) {
            coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
            // Long enough that two taps are never a double tap.
            usleep(800_000)
        }
        XCTAssertTrue(menu.isHittable, "a tap brings the top back", file: file, line: line)
    }
}
