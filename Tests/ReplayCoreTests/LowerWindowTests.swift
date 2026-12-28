import XCTest
@testable import ReplayCore

/// The windows for a place that is lower than the one on the page.
final class LowerWindowTests: XCTestCase {
    private let shown = NormalizedRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)

    private func windows(_ framing: PhotoFraming?, isVideo: Bool = false, faces: [NormalizedRect] = []) -> [NormalizedRect] {
        CropWindow.lower(
            TemplateFrame(aspect: 1.33, faces: faces, framing: framing, isVideo: isVideo),
            in: shown, to: 0.75
        ).map(\.rect)
    }

    func testTheyLieInWhatThePageShows() {
        let all = windows(PhotoFraming())
        XCTAssertFalse(all.isEmpty)
        for window in all {
            XCTAssertEqual(window.x, 0.1, accuracy: 1e-9)
            XCTAssertEqual(window.width, 0.8, accuracy: 1e-9)
            XCTAssertEqual(window.height, 0.6, accuracy: 1e-9)
            XCTAssertGreaterThanOrEqual(window.y, 0.1 - 1e-9)
            XCTAssertLessThanOrEqual(window.y + window.height, 0.9 + 1e-9)
        }
        XCTAssertEqual(try XCTUnwrap(all.first).y, 0.2, accuracy: 0.01, "round the middle")
    }

    func testNothingIsTakenFromWhatNobodyMeasured() {
        XCTAssertTrue(windows(nil).isEmpty)
        // Of a clip the faces are known; one at the foot and one at the top hold both ends.
        let low = NormalizedRect(x: 0.4, y: 0.7, width: 0.1, height: 0.15)
        XCTAssertTrue(windows(nil, isVideo: true, faces: [low]).allSatisfy { $0.y + $0.height > 0.85 })
        XCTAssertFalse(windows(nil, isVideo: true, faces: [low]).isEmpty)
        let high = NormalizedRect(x: 0.4, y: 0.15, width: 0.1, height: 0.15)
        XCTAssertTrue(windows(PhotoFraming(faces: [high]), faces: [low]).isEmpty)
    }

    /// Somebody the page leaves out holds nothing.
    func testWhoIsNotOnThePageDoesNotCount() {
        let outside = NormalizedRect(x: 0.92, y: 0.05, width: 0.06, height: 0.9)
        XCTAssertEqual(windows(PhotoFraming(people: [outside])), windows(PhotoFraming()))
    }

    /// A newborn beside the face of the mother is no face in the crowd.
    func testASmallFaceStaysWhole() {
        let mother = NormalizedRect(x: 0.2, y: 0.2, width: 0.3, height: 0.4)
        let child = NormalizedRect(x: 0.6, y: 0.72, width: 0.08, height: 0.1)
        let all = windows(PhotoFraming(faces: [mother, child]))
        XCTAssertFalse(windows(PhotoFraming(faces: [mother])).allSatisfy { $0.y + $0.height > 0.82 })
        XCTAssertTrue(all.allSatisfy { $0.y + $0.height > 0.82 })
    }

    func testASecondPlaceWherePeopleLookStaysWhole() {
        let rows = (0..<32).map { UInt8($0 < 8 ? 40 : $0 < 14 ? 255 : (22...26).contains($0) ? 128 : 20) }
        let framing = PhotoFraming(attentionRows: rows)
        let all = windows(framing)
        XCTAssertFalse(all.isEmpty)
        XCTAssertTrue(all.allSatisfy { $0.y <= 0.26 && $0.y + $0.height >= 0.83 })
    }
}
