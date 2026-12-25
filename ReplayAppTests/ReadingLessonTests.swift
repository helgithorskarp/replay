import XCTest
@testable import Replay

final class ReadingLessonTests: XCTestCase {
    func testAPictureThatNamesNoCameraIsJudgedBeforeItIsShown() {
        typealias Lesson = AppModel.Lesson
        for round in 0..<4 {
            XCTAssertTrue(Lesson.refused.isWorthArranging(inRound: round))
            XCTAssertTrue(Lesson.doubted.isWorthArranging(inRound: round))
            XCTAssertFalse(Lesson.nothing.isWorthArranging(inRound: round))
        }
        XCTAssertTrue(Lesson.learned.isWorthArranging(inRound: 0))
        XCTAssertFalse(Lesson.learned.isWorthArranging(inRound: 1))
        XCTAssertEqual(max(Lesson.doubted, .learned), .doubted)
    }
}
