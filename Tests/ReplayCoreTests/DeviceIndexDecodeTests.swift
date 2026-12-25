import Foundation
import Testing
@testable import ReplayCore

/// Public source-level persistence gate. The two regression cases that use a
/// private device index are intentionally absent from this distribution.
struct DeviceIndexDecodeTests {
    /// The scan used to ask where a photograph draws the eye, and kept the answer.
    @Test
    func whatIsNoLongerAskedIsPassedOver() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let box = #"{"x":0.1,"y":0.2,"width":0.3,"height":0.4}"#
        let signals = try decoder.decode(VisionSignals.self, from: Data(#"""
        {"assetID":"a","aestheticScore":0.5,"isUtility":false,"faceRects":[\#(box)],
         "sceneLabels":[],"featureVector":[1],"videoFrames":[],"salientRects":[\#(box)]}
        """#.utf8))
        #expect(signals.assetID == "a")
        #expect(signals.faceRects.count == 1)

        let hint = try decoder.decode(CropHint.self, from: Data(#"""
        {"frame":"fullBleed9x16","preferredRect":\#(box),"faceRects":[],
         "saliencyPointX":0.5,"saliencyPointY":0.5}
        """#.utf8))
        #expect(hint.preferredRect?.width == 0.3)
    }

    @Test
    func appPersistedStateDecodesEveryStoredPropertyTolerantly() throws {
        let source = URL(filePath: #filePath)
            .deletingLastPathComponent() // ReplayCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appending(path: "ReplayApp/Infrastructure/AppPersistence.swift")
        let text = try String(contentsOf: source, encoding: .utf8)

        for (structName, decodeForms) in [
            ("PersistedReplayState", ["section(."]),
            ("IndexCheckpoint", ["forKey: ."]),
            // One flag, and a list whose damaged entries cost only themselves.
            ("UserPreferences", ["forKey: .", "flag(.", "readable(."]),
        ] {
            let body = try #require(
                Self.structBody(named: structName, in: text),
                "\(structName) not found in AppPersistence.swift"
            )
            let properties = Self.storedPropertyNames(in: body)
            // The smallest of them has four. Fewer means this read the source wrong.
            #expect(properties.count >= 4, "\(structName) parsed as \(properties)")
            for property in properties {
                #expect(
                    decodeForms.contains { body.contains("\($0)\(property)") },
                    """
                    \(structName).\(property) is not decoded tolerantly. \
                    A missing key must default, never throw: a throw here \
                    quarantines the index and costs the reader their whole \
                    roll on the install that adds the field.
                    """
                )
            }
        }

    }

    private static func structBody(named name: String, in text: String) -> String? {
        guard let start = text.range(of: "struct \(name): Codable") else { return nil }
        var depth = 0
        var started = false
        var body = ""
        for character in text[start.lowerBound...] {
            if character == "{" { depth += 1; started = true }
            if started { body.append(character) }
            if character == "}" {
                depth -= 1
                if depth == 0 { return body }
            }
        }
        return nil
    }

    /// `var name` at one level of indentation, ignoring computed properties
    /// (`var name: T {`) and anything inside a nested initialiser.
    private static func storedPropertyNames(in body: String) -> [String] {
        body.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("    var ") else { return nil }
            let declaration = line.dropFirst("    var ".count)
            let name = declaration.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            guard !name.isEmpty, !declaration.contains("{") else { return nil }
            return String(name)
        }
    }
}
