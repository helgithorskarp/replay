import Foundation
import Testing

@testable import ReplayCore

/// On most phones nearly every photograph is a Live Photo. Whatever is true of a photograph
/// has to be true of one of those, and nobody reads its header: its other half says enough.
struct LivePhotoTests {
    /// Whether the photographs that the tests make are Live Photos. `REPLAY_TEST_LIVE=1` runs
    /// every test that asks here with them.
    @TaskLocal static var everywhere = ProcessInfo.processInfo.environment["REPLAY_TEST_LIVE"] != nil

    /// A picture whose header was read and names no camera was saved, and is no Live Photo.
    static func media(clip: Bool = false, header: Bool? = nil) -> MediaType {
        clip ? .video : everywhere && header != false ? .livePhoto : .photo
    }

    static func read(_ header: Bool?) -> Bool? { everywhere && header == true ? nil : header }

    @Test func theLastPassTakesThemForPhotographs() throws {
        try Self.$everywhere.withValue(true) {
            let last = FullerFeedTests(), gathered = GatheredTests()
            last.whatADayWasPhotographedForIsInItsPost()
            gathered.aSmallChildIsToldMonthByMonth()
            gathered.threeBirdsOfThreeMonthsAreOnePost()
            try OneDayTests().noShotTwiceAndNoFourthOfOneSitting()
        }
    }

    /// Whoever asks for `.photo` forgets the Live Photo: ask for what is no video, and for its
    /// `ProvenanceVerdict` where it matters who took it.
    @Test func noRuleForgetsThem() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ReplayCore")
        let files = try FileManager.default
            .contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        let forgetful = try files.filter {
            let text = try String(contentsOf: $0, encoding: .utf8)
            return text.contains("mediaType == .photo") || text.contains("mediaType != .photo")
        }
        #expect(forgetful.map(\.lastPathComponent) == [])
    }
}
