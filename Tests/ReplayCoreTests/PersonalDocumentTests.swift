import Foundation
import Testing
@testable import ReplayCore

/// Paperwork never ships. A passport data page is a sharply lit portrait, which the
/// learned probe alone would vouch for. Every document here is invented; the label
/// readings are the shape Vision gives a photographed data page.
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
            in: Self.signal(text: ["4111111111111112"])
        ))
    }

    @Test("A blurred strip is still a strip", arguments: [
        // A small letter, a pound sign and a bracket where there were chevrons.
        "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<cc<<<<<<<<<",
        "P£UTOERIKSSON££ANNA£MARIA£££££££",
        "L898902C36UTO7408122F1204159ZE184226B<ccec10",
    ])
    func misreadStrip(line: String) {
        #expect(PersonalDocument.isPresent(in: Self.signal(text: [line])))
    }

    @Test("A card is known by its groups when a digit was misread", arguments: [
        ["4111 1111 1111 1112"],
        ["4I11 1111 11l1 1111"],
        ["3782 822463 1O005"],
        // Its number over several lines, and what stands between them when the
        // card lies on its side.
        ["4111", "1111", "1111", "1111"],
        ["EXAMPLE BANK", "4111 1111", "1111", "12/29", "1111", "A CARDHOLDER"],
        // With other words in the same line, as on the back of a new card.
        ["4111 1111 1111 1111 12/29"],
        ["CARD NO: 4111-1111-1111-1111"],
        ["No.4111111111111111 CVC 123"],
        ["VALID THRU 12/29", "3782 822463 10005 AMEX"],
        // Published test numbers of issuers that write theirs in another way.
        ["2223003122003222"],
        ["3056 930902 5904"],
        ["6205500000000000004"],
    ])
    func misreadCard(lines: [String]) {
        #expect(PersonalDocument.isPresent(in: Self.signal(text: lines)))
    }

    @Test("A card of which the edge of the picture takes a digit is still a card", arguments: [
        ["555 5555 5555 4444"],
        ["5555 5555 5555 444"],
        // On its side it is read group by group. The date it runs out tells.
        ["AMPLE BANK", "242", "4242", "4242", "12/29", "4242", "CARDHOLDER"],
        ["782 822463", "10005", "12/29"],
        ["000056655665556", "VALID THRU 12/29"],
    ])
    func cardOverTheEdge(lines: [String]) {
        #expect(PersonalDocument.isPresent(in: Self.signal(text: lines)))
    }

    @Test("Photographs that merely contain writing are left alone", arguments: [
        ["WELCOME TO THE", "THEATRE OF DREAMS"],
        ["<3 <3 <3"],
        ["GATE 12", "10:45"],
        ["354 555 0199 0000"],
        ["2019", "2020", "2021", "2022"],
        // The years of four titles, over a stand or on a cup.
        ["1934 1938 1982 2006"],
        ["WINNERS 1958 1962 1970 1994 2002"],
        ["9 780306 406157"],
        ["www.example.com/summer/festival/tickets/2024"],
        ["1234 5678 9012"],
        // Not a date on which a card runs out, and years beside one.
        ["31/12/2024", "4711 0815 1234"],
        ["CHAMPIONS 05/12", "2008 2009 2012"],
        ["2010 2011 2012 201"]
    ])
    func ordinaryWriting(lines: [String]) {
        #expect(!PersonalDocument.isPresent(
            in: Self.signal(faces: 3, text: lines)
        ))
    }

    @Test("A flash-lit group that Vision half-reads as a document is spared")
    func groupsAreSpared() {
        // Not flagged as utility: the flag is what separates a photograph of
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
