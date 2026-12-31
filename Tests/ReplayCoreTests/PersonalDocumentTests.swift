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
        // Between other numbers its date says what it is.
        ["5105", "1051", "0510", "5100", "0815", "4711", "12/29"],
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
        ["INCOME TAX DEPARTMENT", "04/07/1988", "Permanent Account Number", "ABCPS1234F"],
        ["KAD PENGENALAN", "MALAYSIA", "880704-14-5123"],
        // This one has no title, but a number with the day of birth in it, to which women
        // add forty.
        ["PROVINSI LAUT TIMUR", "KOTA PULAU", "NIK : 9971040407880003"],
        ["PROVINSI LAUT TIMUR", "NIK", ": 9971044407880003"],
    ])
    func titledCard(lines: [String]) {
        #expect(PersonalDocument.isPresent(in: Self.signal(faces: 1, text: lines)))
        // Without the portrait it takes the many short lines such a card has.
        #expect(!PersonalDocument.isPresent(in: Self.signal(text: Array(lines.prefix(3)))))
        #expect(PersonalDocument.isPresent(
            in: Self.signal(text: lines + ["MARTIN", "ANNA LOUISE", "UTONA"])
        ))
    }

    /// Drawings of cards of nobody, as Vision reads them once it finds out the language by
    /// itself. The dates count from other years, the digits may be Arabic ones, and nothing
    /// stands between a number and the words beside it.
    @Test("A card is known in whatever script it is written", arguments: [
        ["運転免許証", "昭和63年7月4日生", "住所 沖ノ島市1-2-3"],
        ["運転免許証", "2026年（令和08年）08月04日 有効"],
        ["運転免許証", "第123456789012号"],
        ["個人番号", "氏名 海野 花子", "2031年7月4日 有効"],
        ["在留カード", "番号 AB12345678CD"],
        ["주민등록증", "홍바다", "2021.3.12."],
        // On its side, where Vision sees no paper and nobody reads the title.
        ["g u", "880704-1234567"],
        ["자동차운전면허증", "2021.03.12."],
        ["中華民國國民身分證", "出生年月日 民國79年3月7日"],
        ["香港永久性居民身份證", "出生日期 07-03-1990"],
        ["บัตรประจำตัวประชาชน", "11037 02071 81 1", "เกิดวันที่ 4 ก.ค. 2531"],
        ["ใบอนุญาตขับรถยนต์ส่วนบุคคล", "วันอนุญาต 12 มีนาคม 2564"],
        ["Thai National ID Card", "Date of Birth 4 Jul. 1988"],
        ["بطاقة الهوية الوطنية", "تاريخ الميلاد ١٩٨٥/٠٤/١٢"],
        ["بطاقة تحقيق الشخصية", "سمير", "٦٢٣٤٥ ٠١٨٥٠٤١٢٢"],
        ["البطاقة الشخصية", "تاريخ الميلاد ١٩٨٥/٠٤/١٢"],
        ["بطاقة هوية", "سمير", "تاريخ الولادة ١٩٨٥/٠٤/١٢"],
        ["البطاقة الوطنية", "12.04.1985"],
        ["رخصة قيادة", "رقم الرخصة 1045678923"],
        ["ПАСПОРТ", "Дата рождения 04.07.1988"],
        ["Посвідчення водія", "04.07.1988"],
        ["บัตรประจำตัวประชาชน", "1 1037 02071 81 1"],
        ["Resident Identity Card", "784-1988-1234567-1"],
        ["National Identity Card", "42101-1234567-1"],
        ["Assurance maladie", "1 88 07 75 123 456 78"],
        ["g u", "880704 – 1234567"],
        // In the dark a number falls into other pieces, and blurred a digit is a stroke.
        ["بطاقة تحقيق الشخصية", "سمير", "٦٢٣٤٥ ٠١ ٨٥٠٤١٢ ٢"],
        ["بطاقة تحقيق الشخصية", "١٨ شارع البحر", "٦٢٣/٥٠١ ٨٥٠٤١٢٢"],
        ["بطاقة تحقيق الشخصية", "2 880704 01 2345 7"],
        ["Identity Card", "880704 5123 08 7"],
    ])
    func cardInAnyScript(lines: [String]) {
        #expect(PersonalDocument.isPresent(in: Self.signal(faces: 1, text: lines)))
        #expect(PersonalDocument.isOnACard(lines.map {
            RecognizedTextLine(text: $0, confidence: 0.5)
        }))
    }

    @Test("Signs, posters and shelves in those scripts are no cards", arguments: [
        ["運転免許証", "受付", "窓口 3"], ["令和6年7月4日", "夏祭り", "会場 123456789012"],
        ["여권 사진", "2024.03.12.", "889904-1234567"], ["หนังสือเดินทาง", "ช่อง 4"],
        ["พ.ศ. 2531", "12 มีนาคม 2564", "วัดทะเล"], ["متحف البحر", "١٩٨٥/٠٤/١٢"],
        ["رخصة قيادة", "مدرسة البحر"], ["صور", "بطاقة شخصية", "استوديو البحر"],
        // The shop that takes the photographs for them can be called from abroad.
        ["Foto Meer", "Passbilder", "Personalausweis", "Führerschein", "+49 1512 3456789"],
        ["Passport photos", "Identity card", "Open", "+86 138 1234 5678"],
        ["Fotos", "Pasaporte", "Permiso de conducir", "+55 11 91234-5678", "+5511912345678"],
        ["Passport photos", "Identity card", "Open", "49 1512 3456789", "2345 6789 / 2345 6780"],
        ["Pasaporte", "Fotos", "55 11 91234 5678", "55 11 1234 5678 / 5679", "880 1712 345678"],
        // Years, days, hours and the stripes on a bottle or a book.
        ["Führerschein", "2019 2020 2021 2022 2023", "14 15 16 17 18 19 20", "10.00-12.00 14.00-18.00"],
        ["PASSPORT", "Scotch", "Whisky", "70 cl", "5 000299 123456", "978-3-16-148410-0"],
        // Six digits and seven are the number of a thing.
        ["Lot", "Sea fish", "Fresh", "450704 1234567"], ["Bread", "Salt", "1 kg", "500112 3456789"],
        ["Lot", "Sea fish", "Fresh", "450704-9234567", "451704-1234567"],
        // A voucher, and somebody called Nik. The other number has no day in it.
        ["Promo", "Kopi Laut", "9971040407880003", "Berlaku hingga 31-12-2024"],
        ["NIK", "Live at the harbour", "12.03.2021", "9971049907880003"],
    ])
    func signsInAnyScript(lines: [String]) {
        for faces in 0...2 {
            #expect(!PersonalDocument.isPresent(in: Self.signal(faces: faces, text: lines)))
        }
    }

    /// What Vision says of drawings of cards that lie on a table, near and far, and of
    /// people it is as sure of.
    @Test("Only what may be a card is read once more")
    func readOnceMore() {
        func isWorthIt(_ labels: [(String, Double)], faces: Int = 1, size: Double = 0.1) -> Bool {
            PersonalDocument.mayBeACard(
                faces: (0..<faces).map {
                    NormalizedRect(x: 0.2, y: 0.3 * Double($0), width: size, height: size)
                },
                labels: labels.map { SceneLabel($0.0, confidence: $0.1) }
            ) != .noCard
        }
        #expect(isWorthIt([("people", 0.76), ("document", 0.09), ("printed_page", 0.09)]))
        #expect(isWorthIt([("adult", 0.85), ("document", 0.41), ("handwriting", 0.41)], faces: 2))
        // On its side.
        #expect(isWorthIt([("people", 0.73), ("document", 0.08), ("calendar", 0.08)]))
        #expect(!isWorthIt([("people", 0.95), ("outdoor", 0.6), ("sign", 0.3), ("ticket", 0.01)]))
        // As small as on a card, on a laid table and in the grass.
        #expect(isWorthIt([("people", 0.89), ("plate", 0.72), ("document", 0.05)]))
        #expect(isWorthIt([("adult", 0.88), ("grass", 0.72), ("printed_page", 0.034)]))
        #expect(!isWorthIt([("people", 0.89), ("plate", 0.72), ("document", 0.05)], size: 0.5))
        #expect(!isWorthIt([("document", 0.6)], faces: 0))
        #expect(!isWorthIt([("document", 0.6)], size: 0.5))
        // The cards of a family side by side, and a family beside a sheet of paper.
        #expect(isWorthIt([("people", 0.7), ("document", 0.43), ("handwriting", 0.43)], faces: 3))
        #expect(isWorthIt([("people", 0.43), ("document", 0.43), ("printed_page", 0.43)], faces: 4))
        #expect(!isWorthIt([("people", 0.9), ("document", 0.12)], faces: 3))
        #expect(!isWorthIt([("document", 0.6)], faces: 3, size: 0.3))
    }

    /// As Vision sees people beside a sign or a shelf, and a card on a table that is laid.
    @Test("What else is to be seen beside a card is known", arguments: [
        [("people", 0.92), ("structure", 0.79), ("stairs", 0.78), ("document", 0.12)],
        [("people", 0.93), ("outdoor", 0.92), ("sky", 0.92), ("water", 0.74), ("document", 0.1)],
        [("baby", 0.8), ("furniture", 0.6), ("bookshelf", 0.55), ("printed_page", 0.1)],
        [("people", 0.83), ("utensil", 0.79), ("plate", 0.78), ("document", 0.39)],
    ])
    func besideOtherThings(labels: [(String, Double)]) {
        func look(_ labels: [(String, Double)]) -> PersonalDocument.Likeness {
            PersonalDocument.mayBeACard(
                faces: [NormalizedRect(x: 0.2, y: 0.3, width: 0.15, height: 0.15)],
                labels: labels.map { SceneLabel($0.0, confidence: $0.1) }
            )
        }
        #expect(look(labels) == .besideOtherThings)
        #expect(look([labels[0], labels.last!]) == .nothingElse)
        // Hardly any paper is no reason to keep somebody's portrait waiting.
        #expect(look([labels[0], ("document", 0.05)]) == .besideOtherThings)
    }

    @Test("Beside other things a sign says one thing and a card two", arguments: [
        (["海辺自動車学校", "運転免許証", "合格おめでとう", "2024年7月4日"], false),
        (["海辺クリニック", "保険証をご提示ください", "2024年12月2日から", "マイナ保険証"], false),
        (["مدرسة البحر", "رخصة قيادة", "920012345"], false),
        (["مدرسة البحر", "رخصة قيادة", "١٤٤٥/٠٣/١٢"], false),
        (["運転免許証", "昭和63年7月4日生", "第123456789012号"], true),
        (["個人番号", "昭和63年7月4日生", "2031年7月4日 有効"], true),
        (["بطاقة تحقيق الشخصية", "سمير", "٦٢٣٤٥ ٠١٨٥٠٤١٢٢"], true),
        // Both days in one line, or in the years of Arabia.
        (["個人番号カード", "昭和63年7月4日 2031年7月4日まで有効"], true),
        (["بطاقة الهوية الوطنية", "سمير", "١٤٠٥/٠٣/١٢", "١٤٥٢/٠٣/١٢"], true),
        (["رخصة قيادة", "1045678923", "12/03/1405"], true),
        (["Identity Card", "Born 04 JUL 1988 Expires 04 JUL 2031"], true),
        // The strip says it by itself.
        (["PASSPORT", "P<UTOSEA<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<<<<<<", "04.07.1988"], true),
        (["بطاقة التعريف الوطنية", "تاريخ الميلاد 1985.04.12", "109850412003450007"], true),
        (["مدرسة البحر", "بطاقة التعريف", "2024.07.04"], false),
        (["居民身份证", "110000199003070000"], true),
        (["주민등록증", "880704-1234567"], true),
        (["4111 1111 1111 1111"], true),
    ])
    func signOrCard(lines: [String], isACard: Bool) {
        let lines = lines.map { RecognizedTextLine(text: $0, confidence: 0.5) }
        #expect(PersonalDocument.isOnACard(lines, besideOtherThings: true) == isACard)
        #expect(PersonalDocument.isOnACard(lines))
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
        ["2010 2011 2012 201"],
        // The prices on an ice cream van. A pound sign is what a chevron is misread as.
        ["SMALL £3 MEDIUM £4 LARGE £5"],
        ["ADULT £12.50 CHILD £8 FAMILY £35"],
        ["ADULT£12 CHILD£8 FAMILY£35"],
        ["EINTRITT 12£ KINDER 8£ FAMILIE 35£"],
        // Six runners. The last four of these numbers together pass the checksum of a card.
        ["3974", "5427", "5229", "3534", "4515", "5473"]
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
