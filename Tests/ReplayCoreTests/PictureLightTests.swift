import Testing
@testable import ReplayCore

@Suite("The light of a picture")
struct PictureLightTests {
    private let width = PhotoFraming.lightWidth, height = PhotoFraming.lightHeight

    private func light(_ value: (_ x: Int, _ y: Int) -> UInt8) -> [UInt8] {
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let grey = value(x, y)
                pixels += [grey, grey, grey, 255]
            }
        }
        return PhotoFraming.light(rgba: pixels, width: width, height: height)
    }

    /// One bright patch in the dark: a word that crosses it has to be read on
    /// the patch.
    @Test func aBrightPatchIsNotAveragedAway() {
        let cells = light { x, y in x == 9 && y == 6 ? 240 : 30 }
        let bright = 1 * PhotoFraming.lightColumns + 2
        #expect(cells.count == PhotoFraming.lightColumns * PhotoFraming.lightRows)
        for (index, cell) in cells.enumerated() {
            #expect(cell == (index == bright ? 240 : 30))
        }
    }

    @Test func pixelsThatDoNotFillAGridAreNotMeasured() {
        #expect(PhotoFraming.light(rgba: [], width: width, height: height).isEmpty)
        #expect(PhotoFraming.light(rgba: [1, 2, 3, 4], width: 1, height: 1).isEmpty)
    }
}
