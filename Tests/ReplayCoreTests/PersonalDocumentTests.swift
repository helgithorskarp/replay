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

    @Test("A library without such a heart is not held twice")
    func heartsStayWhereTheyAre() {
        let assets = (0..<2_000).map { number in
            AssetRecord(
                stableID: "\(number)", creationDate: Date(timeIntervalSince1970: Double(number)),
                mediaType: .photo, pixelWidth: 4_032, pixelHeight: 3_024,
                isFavorite: number.isMultiple(of: 9)
            )
        }
        func asked(paper: Int?) -> [AssetRecord] {
            PersonalDocument.withoutTheirHearts(
                assets, signals: Dictionary(uniqueKeysWithValues: assets.enumerated().map {
                    ($1.stableID, $0 == paper
                        ? Self.signal(utility: true, faces: 2, labels: Self.dataPage)
                        : Self.signal(faces: 1))
                })
            )
        }
        func home(_ list: [AssetRecord]) -> UnsafeRawPointer? {
            list.withUnsafeBytes { $0.baseAddress }
        }
        #expect(home(asked(paper: nil)) == home(assets))
        let marked = asked(paper: 18)
        #expect(!marked[18].isFavorite && marked[27].isFavorite)
        #expect(marked.count { $0.isFavorite } == assets.count { $0.isFavorite } - 1)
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

    /// Invented cards, as Vision read drawings of them: no strip, no number of a bank.
    @Test("A card with a portrait is known by its title and what is filled in", arguments: [
        ["DRIVING LICENCE", "1. MARTIN", "2. ANNA LOUISE", "3. 04.07.1988 Utona", "5. 104882716"],
        ["1. MARTIN", "4a. 12.03.2021 4b. 11.03.2031"],
        ["RESIDENCE PERMIT", "OKAFOR", "M NGA 14 02 1994"],
        ["HEALTH INSURANCE", "Anna Louise Martin", "A123456780"],
        ["PASSPORT PASSEPORT", "P UTO L898902C3", "ERIKSSON", "12 AUG 1974"],
        ["Führerschein", "MARTIN", "04.07.1988"],
        ["CARTE D'IDENTITÉ", "MARTIN", "04 JUL / JUIL 88"],
        ["居民身份证", "出生 1990年3月7日"],
        ["運転免許証", "104882716"],
        ["บัตรประจำตัวประชาชน", "104882716"],
        // The number has the day of birth in it. No title was read.
        ["BR 9191E", "110000199003070000"],
        ["GOVERNMENT OF INDIA", "1234 5678 9012"],
    ])
    func titledCard(lines: [String]) {
        #expect(PersonalDocument.isPresent(in: Self.signal(faces: 1, text: lines)))
        // Without the portrait it takes the many short lines such a card has.
        #expect(!PersonalDocument.isPresent(in: Self.signal(text: Array(lines.prefix(3)))))
        #expect(PersonalDocument.isPresent(
            in: Self.signal(text: lines + ["MARTIN", "ANNA LOUISE", "UTONA"])
        ))
    }

    /// Numbers and names of nobody, as Vision read drawings of such cards.
    @Test("Half a bank card is known by the words before its date", arguments: [
        ["242 4242", "VALID THRU 12/31"],
        ["UNION", "82 8282 8210", "VALID THRU 11/28"],
        ["5566 5556", "GOOD THRU", "07/30"],
        ["VALID", "THRU 05/28", "5555 4444"],
        ["5555", "444", "GÜLTIG BIS 05/28"],
        ["242 4242", "VÁLIDO HASTA 12/31"],
        ["242 4242", "有効期限 12/31"],
    ])
    func halfACard(lines: [String]) {
        #expect(PersonalDocument.isPresent(in: Self.signal(text: lines)))
    }

    @Test("A small passport page is known by its two dates")
    func smallPassportPage() {
        let page = ["UTONA PASSPORT / PASSEPORT", "9 MAR 1967", "27 NOV 2032"]
        #expect(PersonalDocument.isPresent(in: Self.signal(text: page)))
        #expect(!PersonalDocument.isPresent(in: Self.signal(text: Array(page.prefix(2)))))
    }

    @Test("A note with a PIN or a password needs no utility flag", arguments: [
        ["PIN card 4921", "PIN phone 1370"],
        ["Wi-Fi", "HarbourHome", "password:", "blue-Kettle-4921"],
        ["email", "pw: Sommer2025"],
        ["Mot de passe : lune-4921"],
        ["パスワード4921"],
    ])
    func secrets(lines: [String]) {
        let note = [("document", 0.79), ("sticky_note", 0.79), ("handwriting", 0.21)]
        #expect(PersonalDocument.isPresent(in: Self.signal(labels: note, text: lines)))
        // On no paper it is a wall, and on a board in a café it is for everybody.
        #expect(!PersonalDocument.isPresent(in: Self.signal(text: lines)))
        #expect(!PersonalDocument.isPresent(in: Self.signal(
            labels: [("chalkboard", 0.8), ("handwriting", 0.5)], text: lines
        )))
    }

    @Test("Notes, coupons and boards without them stay", arguments: [
        ["SOUP 1370", "FISH 4921"], ["PIN BADGE 12", "MUSEUM"], ["SPINNING 4921"],
        ["VALID UNTIL 12/31", "TWO FOR ONE"], ["242 4242", "12/31"],
        ["PASSPORT CONTROL", "GATE 12"], ["VALID THRU 12/31/2024", "242 4242"],
    ])
    func notesOfNoSecret(lines: [String]) {
        #expect(!PersonalDocument.isPresent(in: Self.signal(
            labels: [("document", 0.79), ("handwriting", 0.21)], text: lines
        )))
    }

    @Test("Signs, badges, menus and covers are no papers", arguments: [
        ["PASSPORT CONTROL", "GATE 12", "12 AUG 2024", "10:45", "ALL PASSPORTS"],
        ["EUROPEAN UNION", "UTOPIA", "PASSPORT"],
        ["DRIVING LICENCE", "THEORY", "PRACTICE", "OPEN TODAY"],
        ["PASSPORT TO THE STARS", "A NOVEL", "12 August 1949", "9780306406157"],
        ["ANNUAL CONFERENCE", "12 JUNE 2024", "ANNA MARTIN", "SPEAKER", "104882716"],
        ["CITY MARATHON", "12.05.2024", "10488", "ANNA", "FINISHER"],
        ["HEALTH INSURANCE", "OPEN DAY", "12 MAY 2024", "CALL", "0800 1234567"],
        ["SKI PASS", "12.02.2024", "104882716", "ADULT", "1 DAY"],
        ["MENU", "SOUP 4", "FISH 14", "12.03.2021", "WINE 1998"],
        ["You need a driving licence to hire one of our boats today", "12.03.2021", "A", "B", "C"],
        ["CAFE 4a", "3 12 2020", "OPEN", "DAILY", "TEA"],
        ["104882716", "123456789012345678", "TRACKING", "PARCEL"],
    ])
    func namesOnSigns(lines: [String]) {
        for faces in 0...2 {
            #expect(!PersonalDocument.isPresent(in: Self.signal(faces: faces, text: lines)))
        }
    }

    @Test("Photographs that merely contain writing are left alone", arguments: [
        ["WELCOME TO THE", "HOUSE OF WONDERS"],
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
