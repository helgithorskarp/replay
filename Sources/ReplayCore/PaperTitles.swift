import Foundation

/// The third arm of `PersonalDocument`: identity cards, driving licences, residence
/// permits, health cards, and a passport's page without its strip.
///
/// A title by itself is a sign over a counter, the cover of a passport, or a book. So it
/// takes a date with its year or a long number too, which only somebody's own has.
extension PersonalDocument {
    static func isTitled(_ lines: [RecognizedTextLine]) -> Bool {
        guard !RuleSwitches.isDisabled("papers.titles") else { return false }
        // Most of what is written somewhere has no number in it, and is not looked at twice.
        let texts = lines.map(\.text).filter(hasADigit), numbered = texts.map(words)
        if texts.contains(where: isANumberOfKorea) || numbered.contains(where: holdsANumberOfChina)
            || hasALicencesFields(numbered) { return true }
        let hasANumber = zip(texts, numbered).contains {
            !holdsATelephoneNumber($0) && holdsALongNumber($1)
        }
        guard hasANumber || numbered.contains(where: { dates(in: $0) > 0 }) else { return false }
        let lines = lines.map { words(of: $0.text) }
        func names(_ titles: [String]) -> Bool {
            // A sentence about a licence is not one.
            lines.filter { $0.count <= 8 }.map { " \($0.joined(separator: " ")) " }
                .contains { line in titles.contains { line.contains(" \($0) ") } }
        }
        return hasANumber && names(insurances) || names(titles)
            || names(["nik"]) && numbered.contains(where: holdsANumberOfIndonesia)
            || lines.contains { line in
                !line.isEmpty && line.allSatisfy(passports.contains)
                    || titlesWithoutSpaces.contains(where: line.joined().contains)
            }
    }

    /// Two dates, a date and a number, or a number that only a person has: more than the day
    /// or the telephone number on a sign. Both may have been read as one line.
    static func isFilledIn(_ lines: [RecognizedTextLine]) -> Bool {
        let texts = lines.map(\.text).filter(hasADigit), numbered = texts.map(words)
        return texts.contains(where: isANumberOfKorea)
            || numbered.contains { holdsANumberOfChina($0) || isALongNumberInPieces($0) }
            || hasALicencesFields(numbered)
            || zip(texts, numbered).reduce(0) { known, line in
                let isANumber = !holdsATelephoneNumber(line.0) && holdsALongNumber(line.1)
                return known + dates(in: line.1) + (isANumber ? 1 : 0)
            } >= 2
    }

    /// A bank card of which the picture holds too few digits for `showsMostOfACard`. The
    /// words that stand before the date on every card say what the digits are.
    static func isHalfACard(_ lines: [RecognizedTextLine]) -> Bool {
        guard !RuleSwitches.isDisabled("papers.titles") else { return false }
        let digits = lines.map(\.text).filter {
            $0.allSatisfy { $0.isASCII && $0.isNumber || " -".contains($0) }
        }.reduce(0) { $0 + $1.count(where: \.isNumber) }
        guard digits >= 7 else { return false }
        return lines.indices.contains { at in
            let pair = lines[at...].prefix(2)
            return pair.contains { namesAMonthOfAYear($0.text) }
                && holds(beforeACardsDate, in: pair.flatMap { words(of: $0.text) })
        }
    }

    /// Its strip was not read, and beside the word for a passport stands the country. Two
    /// dates are the day somebody was born and the day it runs out.
    static func isASmallPassportPage(_ lines: [RecognizedTextLine]) -> Bool {
        guard !RuleSwitches.isDisabled("papers.titles") else { return false }
        let lines = lines.map { words(of: $0.text) }
        return lines.contains { $0.count <= 8 && $0.contains(where: passports.contains) }
            && lines.count(where: { dates(in: $0) > 0 }) >= 2
    }

    /// PIN card 4921, password: something. Only on paper does it mean anything.
    static func namesASecret(_ lines: [RecognizedTextLine]) -> Bool {
        guard !RuleSwitches.isDisabled("papers.titles") else { return false }
        return lines.map { words(of: $0.text) }.contains { line in
            holds(passwords, in: line) || line.contains("pin") && line.contains {
                (4...8).contains($0.count) && $0.allSatisfy(\.isNumber)
            }
        }
    }

    /// Whether one of these stands there as words of its own. Scripts without spaces have
    /// no such thing.
    private static func holds(_ names: [String], in line: [String]) -> Bool {
        let spaced = " \(line.joined(separator: " ")) ", joined = line.joined()
        return names.contains {
            hasSpaces($0) ? spaced.contains(" \($0) ") : joined.contains($0)
        }
    }

    private static func hasSpaces(_ name: String) -> Bool {
        name.unicodeScalars.allSatisfy { $0.value < 0x0E00 }
    }

    /// Words and numbers, in small letters without accents and in our digits.
    private static func words(of text: String) -> [String] {
        var spaced = "", hadSpaces = true
        if text.utf8.allSatisfy({ $0 < 128 }) { spaced = text.lowercased() } else {
            for character in text.folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil
            ) {
                // Where words have no spaces between them, there is none beside a number.
                if hasSpaces(String(character)) != hadSpaces { spaced += " "; hadSpaces.toggle() }
                spaced += digit(character.unicodeScalars.first!).map(String.init) ?? String(character)
            }
        }
        return spaced.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private static func hasADigit(_ text: String) -> Bool {
        text.utf8.contains { (48...57).contains($0) }
            || text.unicodeScalars.contains { $0.value > 127 && digit($0) != nil }
    }

    /// ٧ and ๗ are a 7.
    private static func digit(_ scalar: Unicode.Scalar) -> Int? {
        guard scalar.properties.generalCategory == .decimalNumber else { return nil }
        return scalar.properties.numericValue.map(Int.init)
    }

    private static func number(_ word: String, in range: ClosedRange<Int>) -> Bool {
        word.count <= 4 && Int(word).map(range.contains) ?? false
    }

    /// How many days with their year stand in a line.
    private static func dates(in line: [String]) -> Int {
        var count = 0, at = 0
        while at < line.count {
            let length = lengthOfADate(line[at...])
            count += min(1, length)
            at += max(1, length)
        }
        return count
    }

    /// 04.07.1988, 1988-07-04, 4 JUL 1988, 04 JUL / JUIL 88, 1988年7月4日. In Thailand
    /// 1988 is 2531, in Arabia 1408, and 昭和63年 in Japan.
    ///
    /// - Returns: how many words it takes, and 0 when these do not begin with one.
    private static func lengthOfADate(_ words: ArraySlice<String>) -> Int {
        let next = Array(words.prefix(5))
        guard next.count >= 3 else { return 0 }
        if next.count == 5, number(next[0], in: 1...2_100), "年년".contains(next[1].prefix(1)),
           number(next[2], in: 1...12), "月월".contains(next[3].prefix(1)),
           number(next[4], in: 1...31) { return 5 }
        func isAYear(_ word: String) -> Bool {
            [1_900...2_100, 2_443...2_643, 1_330...1_480].contains { number(word, in: $0) }
        }
        func isAMonth(_ word: String) -> Bool {
            (3...10).contains(word.count) && word.allSatisfy(\.isLetter)
        }
        if isAYear(next[0]) {
            return number(next[1], in: 1...12) && number(next[2], in: 1...31) ? 3 : 0
        }
        guard number(next[0], in: 1...31) else { return 0 }
        if number(next[1], in: 1...31) { return isAYear(next[2]) ? 3 : 0 }
        guard isAMonth(next[1]) else { return 0 }
        if isAYear(next[2]) { return 3 }
        return next.count >= 4 && isAMonth(next[2]) && next[3].count >= 2
            && number(next[3], in: 0...2_100) ? 4 : 0
    }

    /// L898902C3, 104882716, 1234 5678 9012, 078-05-1120. Not a telephone number, which begins
    /// with a nought or is shorter than the last, and none with fewer digits. With its country
    /// in front it is as long as the longest of these, but stands in other groups.
    private static func holdsALongNumber(_ line: [String]) -> Bool {
        let numbers = line.filter { $0.allSatisfy(\.isNumber) }.map(\.count)
        return groups.contains(numbers) || isALongNumberInPieces(line) || line.contains { word in
            (8...20).contains(word.count) && !word.hasPrefix("0")
                && word.count(where: \.isNumber) >= 6 && word.allSatisfy(\.isASCII)
        }
    }

    /// 62345 01 850412 2: thirteen digits or more and nothing else, in whatever pieces they
    /// were read. Years, days and hours have no longer piece. A telephone number begins with
    /// a nought or its country, or two stand in the line, and 5 000299 123456 is on a bottle.
    private static func isALongNumberInPieces(_ line: [String]) -> Bool {
        let sizes = line.map(\.count), half = line.count / 2
        return line.allSatisfy { $0.allSatisfy(\.isNumber) }
            && (13...20).contains(sizes.reduce(0, +))
            && line.contains { $0.count >= 4 && !number($0, in: 1_800...2_100) }
            && !line[0].hasPrefix("0") && !isACountrysCode(line[0]) && sizes != [1, 6, 6]
            && !(line.count >= 4 && sizes.prefix(half) == sizes.suffix(half))
    }

    /// 49 and 351. Two digits are a country, or a third belongs to them. The countries of one
    /// digit, 1 and 7, have shorter numbers.
    private static func isACountrysCode(_ word: String) -> Bool {
        guard let first = word.first, !"017".contains(first) else { return false }
        return word.count == (countries.contains(String(word.prefix(2))) ? 2 : 3)
    }

    private static let countries: Set<String> = [
        "20", "27", "30", "31", "32", "33", "34", "36", "39", "40", "41", "43", "44", "45", "46",
        "47", "48", "49", "51", "52", "53", "54", "55", "56", "57", "58", "60", "61", "62", "63",
        "64", "65", "66", "81", "82", "84", "86", "90", "91", "92", "93", "94", "95", "98",
    ]

    /// How the numbers of people are written: 1234 5678 9012 and 078-05-1120, in Thailand
    /// 1 1037 02071 81 1, of which the first two may be read as one, in the Emirates
    /// 784-1988-1234567-1, in Pakistan 42101-1234567-1, in France 1 88 07 75 123 456 78, in
    /// Malaysia 880704-14-5123.
    private static let groups: Set<[Int]> = [
        [4, 4, 4], [3, 2, 4], [1, 4, 5, 2, 1], [5, 5, 2, 1], [3, 4, 7, 1], [5, 7, 1],
        [1, 2, 2, 2, 3, 3, 2], [6, 2, 4],
    ]

    /// +49 1512 3456789
    private static func holdsATelephoneNumber(_ text: String) -> Bool {
        zip(text, text.dropFirst()).contains { $0 == "+" && $1.isNumber }
    }

    /// The number of a citizen of Korea begins with the day they were born, and behind the
    /// dash stands the century: 880704-1234567. Without a dash it is the number of some thing.
    private static func isANumberOfKorea(_ text: String) -> Bool {
        let halves = text.split { "-‐‑–−".contains($0) }.map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        return halves.map(\.count) == [6, 7] && halves.joined().allSatisfy(\.isNumber)
            && number(String(halves[0].dropFirst(2).prefix(2)), in: 1...12)
            && number(String(halves[0].suffix(2)), in: 1...31)
            && number(String(halves[1].prefix(1)), in: 1...8)
    }

    /// The number of a citizen of China, whose middle is the day they were born. Of
    /// other numbers as long hardly one has a province in front and a day there.
    private static func holdsANumberOfChina(_ line: [String]) -> Bool {
        line.contains { word in
            guard word.count == 18, word.dropLast().allSatisfy({ $0.isASCII && $0.isNumber }),
                  word.last?.isNumber == true || word.last == "x"
            else { return false }
            let digits = Array(word)
            func part(_ range: Range<Int>) -> String { String(digits[range]) }
            return number(part(0..<2), in: 11...83) && number(part(6..<10), in: 1_900...2_100)
                && number(part(10..<12), in: 1...12) && number(part(12..<14), in: 1...31)
        }
    }

    /// The card of a citizen of Indonesia has no title. It has a number, called NIK, whose
    /// middle is the day they were born. Women add forty to it.
    private static func holdsANumberOfIndonesia(_ line: [String]) -> Bool {
        line.contains { word in
            guard word.count == 16, word.allSatisfy(\.isNumber) else { return false }
            let day = word.dropFirst(6).prefix(2), month = word.dropFirst(8).prefix(2)
            return number(String(month), in: 1...12)
                && [1...31, 41...71].contains { number(String(day), in: $0) }
        }
    }

    /// In half the world the fields of a driving licence are numbered alike: 3 is when
    /// somebody was born, 4a and 4b since when and until when it holds.
    private static func hasALicencesFields(_ lines: [[String]]) -> Bool {
        var fields: Set<String> = []
        for line in lines {
            for at in line.indices where ["3", "4a", "4b"].contains(line[at]) {
                let date = line[(at + 1)...].prefix(3)
                if date.count == 3, zip(date, [1...31, 1...12, 0...2_100]).allSatisfy({
                    $0.count >= 2 && number($0, in: $1)
                }) { fields.insert(line[at]) }
            }
        }
        return fields.count >= 2
    }

    /// Nothing else may stand in the line: PASSPORT CONTROL is a sign.
    private static let passports: Set<String> = [
        "passport", "passeport", "pasaporte", "passaporto", "passaporte", "reisepass", "паспорт",
        "旅券", "여권",
    ]
    private static let titles = [
        "driving licence", "driving license", "driver licence", "driver license",
        "driver s licence", "driver s license", "drivers license", "drivers licence",
        "permis de conduire", "permiso de conduccion", "permiso de conducir",
        "licencia de conducir", "licencia de conduccion", "patente di guida",
        "carta de conducao", "carteira nacional de habilitacao", "fuhrerschein", "rijbewijs",
        "korkort", "kørekort", "førerkort", "okuskirteini", "ajokortti", "prawo jazdy",
        "surucu belgesi", "giay phep lai xe", "водительское удостоверение", "identity card",
        "identification card", "carte d identite", "personalausweis",
        "carte nationale d identite", "documento nacional de identidad", "carta d identita",
        "cedula de ciudadania", "credencial para votar", "cartao de cidadao",
        "carteira de identidade", "identiteitskaart", "identitetskort", "nafnskirteini",
        "henkilokortti", "dowod osobisty", "kimlik karti", "can cuoc cong dan",
        "residence permit", "titre de sejour", "aufenthaltstitel", "permiso de residencia",
        "permesso di soggiorno", "permanent resident", "employment authorization",
        "national id card", "kad pengenalan", "permanent account number",
        "вид на жительство", "удостоверение личности",
        "посвідчення водія", "паспорт громадянина", "паспорт гражданина",
    ]
    /// Also the name of a business, and on its sign may be a date.
    private static let insurances = [
        "health insurance", "health card", "insurance card", "medicare", "social security",
        "gesundheitskarte", "assurance maladie", "tarjeta sanitaria", "tessera sanitaria",
        "government of india", "income tax department",
    ]
    private static let beforeACardsDate = [
        "valid thru", "good thru", "valid until", "valid through", "expires",
        "expiry", "gultig bis", "valable jusqu au", "expire fin", "expire a fin",
        "valido hasta", "valida hasta", "vence", "valido fino a", "scade", "scadenza",
        "valido ate", "valida ate", "validade", "geldig tot", "gyldig til", "utløper",
        "giltig till", "gildir til", "voimassa", "wazna do", "son kullanma", "действительна до",
        "有効期限", "有效期", "유효기간",
    ].map { hasSpaces($0) ? $0 : words(of: $0).joined() }
    private static let passwords = [
        "password", "passwords", "passcode", "pw", "pwd", "passwort", "kennwort",
        "mot de passe", "contrasena", "senha", "palavra passe", "wachtwoord", "losenord",
        "adgangskode", "passord", "lykilorð", "salasana", "hasło", "sifre", "пароль",
        "密码", "密碼", "パスワード", "비밀번호",
    ].map { hasSpaces($0) ? $0 : words(of: $0).joined() }
    /// Mostly found by the reader that finds out the script by itself (`isOnACard`).
    private static let titlesWithoutSpaces = [
        "身份证", "身份證", "身分證", "驾驶证", "駕駛執照", "护照", "護照", "居留证", "居留證",
        "運転免許証", "在留カード", "個人番号", "保険者証", "保険証",
        "주민등록증", "운전면허증", "외국인등록증", "건강보험증",
        "بطاقة الهوية", "هوية وطنية", "هوية مقيم", "تحقيق الشخصية", "رخصة القيادة", "رخصة قيادة",
        "رخصة السياقة", "رخصة سياقة", "جواز سفر", "بطاقة التعريف",
        "البطاقة الشخصية", "بطاقة شخصية", "بطاقة هوية", "البطاقة الوطنية",
        "บัตรประจำตัวประชาชน", "ใบอนุญาตขับ", "หนังสือเดินทาง",
    ].map { words(of: $0).joined() }
}
