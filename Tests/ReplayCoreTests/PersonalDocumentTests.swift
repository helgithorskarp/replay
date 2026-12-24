import Foundation
import Testing
@testable import ReplayCore

/// PAPERWORK NEVER SHIPS.
///
/// A passport's data page is a portrait, sharply lit, and that is all the
/// learned probe can see, so left to itself the probe vouches for one. Every
/// document here is invented; the label readings are the shape Vision gives a
/// photographed data page.
@Suite("Paperwork never ships")
struct PersonalDocumentTests {
    private static func signal(
        utility: Bool = false,
        faces: Int = 0,
        labels: [(String, Double)] = [("people", 0.8), ("adult", 0.8)],
        text: [String] = []
    ) -> VisionSignals {
        VisionSignals(
            assetID: "frame",
            aestheticScore: 0.56,
            isUtility: utility,
            faceRects: (0..<faces).map {
                NormalizedRect(
                    x: 0.2, y: 0.2 + 0.3 * Double($0), width: 0.13, height: 0.1
                )
            },
            sceneLabels: labels.map { SceneLabel($0.0, confidence: $0.1) },
            recognizedText: text.map {
                RecognizedTextLine(text: $0, confidence: 1)
            }
        )
    }

    private static let dataPage: [(String, Double)] = [
        ("people", 0.82), ("adult", 0.82), ("document", 0.17),
        ("printed_page", 0.15), ("handwriting", 0.13), ("suit", 0.1)
    ]

    @Test("A data page is caught on its labels, before any text is read")
    func labelsAlone() {
        #expect(PersonalDocument.isPresent(
            in: Self.signal(utility: true, faces: 2, labels: Self.dataPage)
        ))
    }

    @Test("The machine-readable strip convicts by itself", arguments: [
        "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<",
        "L898902C3<6UTO7408122F1204159<<<<<<<<06",
        "X1234567<8UTO«0011223M3001017«<4"
    ])
    func machineReadableStrip(line: String) {
        #expect(PersonalDocument.isPresent(
            in: Self.signal(faces: 1, text: ["A sunny day", line])
        ))
    }

    @Test("A payment card convicts on its own check digit")
    func paymentCard() {
        // 4111 1111 1111 1111 is the published test number; one digit off
        // fails the checksum and is just a long number.
        #expect(PersonalDocument.isPresent(
            in: Self.signal(text: ["4111 1111 1111 1111"])
        ))
        #expect(!PersonalDocument.isPresent(
            in: Self.signal(text: ["4111 1111 1111 1112"])
        ))
    }

    @Test("Photographs that merely contain writing are left alone", arguments: [
        ["WELCOME TO THE", "THEATRE OF DREAMS"],
        ["<3 <3 <3"],
        ["GATE 12", "10:45"],
        ["354 555 0199 0000"]
    ])
    func ordinaryWriting(lines: [String]) {
        #expect(!PersonalDocument.isPresent(
            in: Self.signal(faces: 3, text: lines)
        ))
    }

    @Test("A flash-lit group that Vision half-reads as a document is spared")
    func groupsAreSpared() {
        // Not flagged as utility: the flag is what separates a photograph OF
        // paper from people under a flash.
        #expect(!PersonalDocument.isPresent(in: Self.signal(
            faces: 7,
            labels: [("people", 0.9), ("document", 0.21), ("printed_page", 0.18)]
        )))
    }

    @Test("Nothing vouches for paperwork, not even the probe or a favourite")
    func wallIsAbsolute() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func asset(_ id: String, _ minute: Double) -> AssetRecord {
            var asset = AssetRecord(
                stableID: id,
                creationDate: start.addingTimeInterval(minute * 60),
                pixelWidth: 3024, pixelHeight: 4032,
                isFavorite: id == "page",
                hasCameraMetadata: true
            )
            asset.coordinate = Coordinate(latitude: 64, longitude: -22)
            return asset
        }
        var page = Self.signal(utility: true, faces: 2, labels: Self.dataPage)
        page.assetID = "page"
        page.featureVector = [1]
        var friends = Self.signal(faces: 2)
        friends.assetID = "friends"
        friends.featureVector = [1]

        // A probe that is certain every frame is a memory.
        var configuration = TuningConfiguration.default
        configuration.junkProbe = JunkProbe(weights: [0], bias: -20)
        let result = CoreDedupePolicy.run(
            assets: [asset("page", 0), asset("friends", 1)],
            sessions: [],
            signals: ["page": page, "friends": friends],
            configuration: configuration
        )
        #expect(
            result.decision(for: "page")?.disposition
                == .junk(reason: .semanticUtility)
                || RuleSwitches.isDisabled("wall.personalDocument")
        )
        #expect(result.decision(for: "friends")?.disposition == .available)
    }
}
