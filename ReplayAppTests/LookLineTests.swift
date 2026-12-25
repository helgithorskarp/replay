import XCTest
@testable import Replay

@MainActor
final class LookLineTests: XCTestCase {
    private func all(_ line: LookLine) -> [String] {
        var ids: [String] = []
        while let id = line.next() { ids.append(id) }
        return ids
    }

    func testWhatIsUrgentGoesFirstAndNothingIsLost() {
        let line = LookLine(["a", "b", "c", "d"])
        XCTAssertEqual(line.next(), "a")
        line.putFirst(["d", "x"])
        XCTAssertEqual(line.count, 4)
        XCTAssertEqual(Array(line.upcoming(2)), ["d", "x"])
        XCTAssertEqual(all(line), ["d", "x", "b", "c"])
        XCTAssertTrue(line.isEmpty)
        XCTAssertTrue(line.upcoming(3).isEmpty)
    }

    func testNobodyIsLookedAtTwice() {
        let line = LookLine(["a", "b", "c"])
        XCTAssertEqual(line.next(), "a")
        XCTAssertEqual(line.next(), "b")
        line.putFirst(["b", "c", "x"])
        XCTAssertEqual(line.next(), "c")
        line.putFirst(["a", "c", "y"])
        XCTAssertEqual(all(line), ["y", "x"])
    }

    func testAnEmptyLineCanBeFilledAgain() {
        let line = LookLine([])
        XCTAssertNil(line.next())
        line.putFirst(["a"])
        XCTAssertEqual(all(line), ["a"])
    }

    func testNothingLeavesAClosedLine() {
        let line = LookLine(["a", "b"])
        line.close()
        line.putFirst(["c"])
        XCTAssertNil(line.next())
        XCTAssertEqual(line.count, 0)
    }
}
