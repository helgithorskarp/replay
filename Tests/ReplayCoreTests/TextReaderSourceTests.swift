import Foundation
import Testing

/// Apple's newer text request ended the app four times in two days of testing: it
/// builds a careful reader for every picture, and two pictures at once were enough.
/// `TextReader` says what is asked in its place, and nothing may go around it.
@Suite("Text readers")
struct TextReaderSourceTests {
    @Test("the careful reader is never asked through the newer request")
    func theCarefulReaderKeepsToTheOlderRequest() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        var asking: [String] = []
        for folder in ["ReplayApp", "Sources"] {
            let files = try #require(FileManager.default.enumerator(
                at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil
            ))
            for case let file as URL in files where file.pathExtension == "swift" {
                let code = try String(contentsOf: file, encoding: .utf8)
                    .split(separator: "\n")
                    .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                for (line, next) in zip(code, code.dropFirst())
                where line.contains(#/(^|[^N])RecognizeTextRequest\(/#) {
                    #expect(next.contains(".fast"), "\(file.lastPathComponent): \(line)")
                    asking.append(file.lastPathComponent)
                }
            }
        }
        // The Mac tools link to the app's file.
        #expect(Set(asking) == ["TextReader.swift"])
    }
}
