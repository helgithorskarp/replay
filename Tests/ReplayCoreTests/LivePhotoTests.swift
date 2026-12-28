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

    @Test func theLastPassTakesThemForPhotographs() {
        Self.$everywhere.withValue(true) { FullerFeedTests().whatSomebodyTookAgainAndAgainIsAPost() }
    }

    /// A rule may ask for `.photo` alone only when it asks about a picture that no camera
    /// signed. Everywhere else that forgets the Live Photo: ask for what is no video.
    @Test func noRuleForgetsThem() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ReplayCore")
        var asking: [String: Int] = [:], read = 0
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            read += 1
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            let count = lines.count { $0.contains("mediaType == .photo") || $0.contains("mediaType != .photo") }
            if count > 0 { asking[file.lastPathComponent] = count }
        }
        #expect(read > 50)
        #expect(asking == [
            "LetteredPicture.swift": 1, "LostHeaders.swift": 1, "M2VisionPolicy.swift": 1,
            "OwnLife.swift": 4, "PageSizes.swift": 1, "SavedContentProvenance.swift": 1,
        ])
    }
}
