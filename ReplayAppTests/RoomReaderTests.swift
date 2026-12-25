import SwiftUI
import XCTest
@testable import Replay

@MainActor
final class RoomReaderTests: XCTestCase {
    /// SwiftUI's drawing thread may ask for what is in a room. With a closure of
    /// the main actor this does not fail, it ends the process.
    func testTheRoomMayBeAskedForOnAnyThread() async {
        let reader = RoomReader.reader { _ in Color.red }
        // Nobody can make a proxy but SwiftUI, and this one is never asked.
        let memory = UnsafeMutableRawPointer.allocate(
            byteCount: MemoryLayout<GeometryProxy>.size,
            alignment: MemoryLayout<GeometryProxy>.alignment
        )
        defer { memory.deallocate() }
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<GeometryProxy>.size)
        nonisolated(unsafe) let room = memory.load(as: GeometryProxy.self)
        nonisolated(unsafe) let content = reader.content
        let asked = expectation(description: "asked off the main thread")
        DispatchQueue.global().async {
            XCTAssertFalse(Thread.isMainThread)
            _ = content(room)
            asked.fulfill()
        }
        await fulfillment(of: [asked], timeout: 10)
    }
}
