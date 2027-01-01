import Foundation

/// A photograph of somebody's papers.
///
/// Passports, driving licences, payment cards, tickets, letters. People
/// photograph them constantly, for reasons that have nothing to do with
/// remembering anything, and one of them reaching a feed that is built to be
/// shown to friends is not a taste problem. So this is the one wall in the
/// project with no appeal: it is asked before the learned probe is allowed to
/// vouch, a face does not veto it (the portrait IS the document), and
/// favouriting does not spare it.
///
/// Two independent ways to be sure, because either can be missing:
///
///  1. The writing, when there was enough resolution to read it. The strip at
///     the foot of a passport and the number on a payment card are the only
///     text in a camera roll that identify themselves: one is padded with
///     chevrons, the other carries its own check digit.
///  2. The picture, always. Vision flags the frame as utility and spreads its
///     paper labels across it. No single label is ever confident — a data page
///     reads `document 0.17, printed_page 0.15, handwriting 0.13` — which is
///     how it slid under every per-label bar here, so it is the SUM that is
///     asked. The utility flag is what keeps a flash-lit group photograph that
///     Vision half-reads as a document out of this.
///  3. The title of a card or a page, and what is only filled in on somebody's own.
///     On a note, a PIN or a password.
///
/// Beyond what the other walls catch, the picture arm takes only a few frames:
/// paper, cards, slides, menus, shop shelves.
public enum PersonalDocument {
    static func isPresent(in signal: VisionSignals) -> Bool {
        let lines = signal.recognizedText ?? []
        if isWritten(in: lines) || hasAPortrait(signal) && isTitled(lines) { return true }
        return share(ofPaperIn: signal) >= paperShare
            && (signal.isUtility && !isADrawing(signal)
                || isANote(signal) && namesASecret(lines))
    }

    /// A child's drawing with a name on it looks like a paper that is of use, and like a
    /// drawing before that. It stays out like one, unless somebody gave it a heart.
    static func isADrawingLikeAPaper(_ signal: VisionSignals) -> Bool {
        signal.isUtility && share(ofPaperIn: signal) >= paperShare && isADrawing(signal)
    }

    /// Vision is at least as sure of the drawing as of all the paper, and sees no portrait.
    private static func isADrawing(_ signal: VisionSignals) -> Bool {
        guard !RuleSwitches.isDisabled("heart.onDrawings") else { return false }
        let drawn = signal.sceneLabels.filter { ["art", "illustrations"].contains($0.label) }
            .map(\.confidence).max() ?? 0
        return drawn >= 0.3 && drawn >= share(ofPaperIn: signal) && !hasAPortrait(signal)
    }

    /// Whether this may be one of which too little was read: something useless that is half
    /// a paper, or half a paper or something useless with letters in which nothing else is
    /// to be seen but a portrait. Too little to refuse it, and enough that a heart on it
    /// is none.
    static func mayBePresent(in signal: VisionSignals) -> Bool {
        let isHalfAPaper = share(ofPaperIn: signal) >= paperShare / 2
        if signal.isUtility, isHalfAPaper, !isADrawing(signal) { return true }
        let sure = signal.sceneLabels.filter { $0.confidence >= 0.3 }
        guard showsOnlyACard(sure, withAPortrait: hasAPortrait(signal)) else { return false }
        return isHalfAPaper || signal.isUtility
            && (sure.isEmpty || signal.recognizedText?.isEmpty == false
                || signal.textRegionCount ?? 0 >= 2)
    }

    /// Whether nothing else is to be seen, going by what Vision is sure of. A drawing, a
    /// staircase and a shelf behind somebody have a name.
    private static func showsOnlyACard(_ sure: [SceneLabel], withAPortrait: Bool) -> Bool {
        sure.allSatisfy {
            surfaces.contains($0.label) || paper.contains($0.label)
                || withAPortrait && person.contains($0.label)
        }
    }

    /// Somebody who gives their card a heart wants to find it again, not to meet it in the
    /// feed. This is asked once, before anything else reads a heart.
    static func withoutTheirHearts(
        _ assets: [AssetRecord], signals: [String: VisionSignals]
    ) -> [AssetRecord] {
        guard !RuleSwitches.isDisabled("papers.titles") else { return assets }
        // Most libraries have no such heart, and theirs is not held in memory twice.
        var assets = assets
        for at in assets.indices where assets[at].isFavorite {
            if without(papersIn: [assets[at].stableID], signals: signals).isEmpty {
                assets[at] = assets[at].withoutItsHeart
            }
        }
        return assets
    }

    /// The same for hearts that were given in the app.
    static func without(papersIn loved: Set<String>, signals: [String: VisionSignals]) -> Set<String> {
        guard !RuleSwitches.isDisabled("papers.titles") else { return loved }
        return loved.filter { id in
            signals[id].map { !isPresent(in: $0) && !mayBePresent(in: $0) } ?? true
        }
    }

    /// Not a board that hangs there for everybody to read.
    private static func isANote(_ signal: VisionSignals) -> Bool {
        !signal.sceneLabels.contains { $0.label == "chalkboard" && $0.confidence >= 0.3 }
    }

    private static func share(ofPaperIn signal: VisionSignals) -> Double {
        share(ofPaperIn: signal.sceneLabels)
    }

    private static func share(ofPaperIn labels: [SceneLabel]) -> Double {
        labels.reduce(0) { sum, label in
            paper.contains(label.label) ? sum + label.confidence : sum
        }
    }

    /// Whether these words are a passport's strip or a card's number. Or those of an
    /// identity card, which are several short lines.
    public static func isWritten(in lines: [RecognizedTextLine]) -> Bool {
        lines.count(where: { $0.text.count <= 40 }) >= 4 && isTitled(lines)
            || holdsAStripOrANumber(lines)
    }

    /// What stands on nothing else, also when some of it was misread: a blurred strip, a card
    /// on its side.
    private static func holdsAStripOrANumber(_ lines: [RecognizedTextLine]) -> Bool {
        if isHalfACard(lines) || isASmallPassportPage(lines) { return true }
        if lines.contains(where: {
            isMachineReadable($0.text) || isPaymentCard($0.text)
        }) { return true }
        guard !RuleSwitches.isDisabled("wall.misreadPapers") else { return false }
        return lines.contains {
            isMisreadStrip($0.text) || isGroupedLikeACard($0.text)
        } || holdsACardInPieces(lines) || showsMostOfACard(lines)
    }

    public enum Likeness: Sendable {
        case noCard
        /// A card on a table that is laid, or somebody beside a sign or a shelf.
        case besideOtherThings
        case nothingElse
    }

    /// Whether a picture is worth reading once more, in whatever script: it has a portrait as
    /// small as on a card, and any paper at all. Few pictures of a feed are like that.
    /// More than two faces may be the cards of a family, which are a good deal of paper. On a
    /// laid table Vision sees hardly any in a card, so that little is enough, and is never all
    /// there is to be seen.
    public static func mayBeACard(faces: [NormalizedRect], labels: [SceneLabel]) -> Likeness {
        let surest = labels.filter { paper.contains($0.label) }.map(\.confidence).max() ?? 0
        guard !RuleSwitches.isDisabled("papers.anyScript"), surest >= 0.03,
              holdsAPortrait(faces) || faces.count > 2 && faces.allSatisfy(isAsSmallAsOnACard)
                && share(ofPaperIn: labels) >= paperShare
        else { return .noCard }
        let sure = labels.filter { $0.confidence >= 0.3 }
        return surest >= 0.08 && showsOnlyACard(sure, withAPortrait: true)
            ? .nothingElse : .besideOtherThings
    }

    /// Whether what was read on such a picture is on a card. Beside other things a title and a
    /// date may be a sign: a driving school's, with the day somebody passed.
    public static func isOnACard(
        _ lines: [RecognizedTextLine], besideOtherThings: Bool = false
    ) -> Bool {
        holdsAStripOrANumber(lines)
            || isTitled(lines) && (!besideOtherThings || isFilledIn(lines))
    }

    /// These posts without the pictures of somebody's papers. What else is in a post was
    /// no paper, and it stays the post it was, with its heart.
    ///
    /// A finished feed keeps its stories whatever is learned later. This is an
    /// exception, and `PageSizes` the other one: the writing on a frame may be
    /// read long after its post was made, when the original comes down from iCloud.
    public static func removed(
        from queue: [PostSpec], signals: [String: VisionSignals]
    ) -> [PostSpec] {
        guard !RuleSwitches.isDisabled("wall.personalDocument") else {
            return queue
        }
        return queue.compactMap { post in
            guard var rest = post.keepingOnly({ !(signals[$0].map(isPresent) ?? false) })
            else { return nil }
            guard rest.orderedAssetIDs.count < post.orderedAssetIDs.count,
                  rest.orderedAssetIDs.count == 1 else { return rest }
            rest.archetype = .heroShot
            return post.archetype == .thenAndNow ? nil : rest
        }
    }

    /// One face or two, as small as on a card: some print a second, paler one.
    private static func hasAPortrait(_ signal: VisionSignals) -> Bool {
        holdsAPortrait(signal.faceRects)
    }

    private static func holdsAPortrait(_ faces: [NormalizedRect]) -> Bool {
        (1...2).contains(faces.count) && faces.contains(where: isAsSmallAsOnACard)
    }

    private static func isAsSmallAsOnACard(_ face: NormalizedRect) -> Bool {
        (0.003...0.08).contains(face.width * face.height)
    }

    private static let paper: Set<String> = [
        "document", "printed_page", "handwriting", "ticket", "receipt",
        "envelope", "passport", "id_card", "credit_card"
    ]
    private static let paperShare = 0.30
    /// What Vision says of a card or a sheet besides, and of the table it lies on.
    private static let surfaces: Set<String> = [
        "sign", "screenshot", "sticky_note", "calendar", "chart", "diagram",
        "structure", "wood_processed", "material", "textile",
    ]
    private static let person: Set<String> = [
        "people", "adult", "teen", "child", "baby", "clothing", "suit", "necktie", "jacket",
        "eyeglasses", "optical_equipment",
    ]

    /// The strip on a passport or identity card: a long unbroken run of
    /// capitals and digits padded with chevrons. Text recognition sometimes
    /// returns the chevrons as guillemets.
    static func isMachineReadable(_ text: String) -> Bool {
        let run = text.filter { !$0.isWhitespace }
        guard run.count >= 20 else { return false }
        let padding = run.filter { "<«‹".contains($0) }.count
        return padding >= 3 && run.allSatisfy {
            "<«‹".contains($0) || $0.isNumber || $0.isUppercase
        }
    }

    /// A payment-card number: its digits and nothing else that satisfy the Luhn
    /// checksum every issuer uses. One arbitrary number in ten passes, which is
    /// why the length and the bareness are part of it.
    static func isPaymentCard(_ text: String) -> Bool {
        guard text.allSatisfy({ $0.isASCII && $0.isNumber || " -".contains($0) })
        else { return false }
        let digits = text.compactMap(\.wholeNumberValue)
        guard isLikeAnIssuers(digits) else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, item in
            guard item.offset % 2 == 1 else { return sum + item.element }
            let doubled = item.element * 2
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }

    /// The lengths and first digits that cards have.
    private static func isLikeAnIssuers(_ digits: [Int]) -> Bool {
        let isUsual = (15...16).contains(digits.count) && (3...6).contains(digits[0])
        guard !isUsual, !RuleSwitches.isDisabled("wall.misreadPapers") else { return isUsual }
        let first = digits.prefix(4).reduce(0) { $0 * 10 + $1 }
        return switch digits.count {
        case 16: (2_221...2_720).contains(first)
        case 14: (3_000...3_059).contains(first) || [36, 38, 39].contains(first / 100)
        case 19: first / 1_000 == 4 || first / 100 == 62
        default: false
        }
    }

    /// A strip some of whose characters were misread. One in five may be wrong.
    ///
    /// Either it still has its padding, or it is one long word of capitals and
    /// digits: the second line of a passport, whose padding is short.
    static func isMisreadStrip(_ text: String) -> Bool {
        func belongs(_ character: Character) -> Bool {
            isFiller(character) || character.isNumber || character.isUppercase
        }
        func isMostlyItsOwn(_ run: some Collection<Character>) -> Bool {
            run.count(where: belongs) * 5 >= run.count * 4
        }
        let run = text.filter { !$0.isWhitespace }
        if run.count >= 20, text.split(whereSeparator: \.isWhitespace).map(fillers).reduce(0, +) >= 3,
           run.count(where: { $0.isNumber || $0.isUppercase }) >= 8,
           isMostlyItsOwn(run) { return true }
        return text.split(whereSeparator: \.isWhitespace).contains { word in
            word.count >= 28 && word.count(where: \.isNumber) >= 10
                && word.count(where: \.isUppercase) >= 5 && isMostlyItsOwn(word)
        }
    }

    /// What a chevron is read as.
    private static func isFiller(_ character: Character) -> Bool {
        "<«‹£".contains(character)
    }

    /// The chevrons of a word. A pound sign beside a number is the price of an ice cream.
    private static func fillers(of word: Substring) -> Int {
        let count = word.count(where: isFiller)
        guard count == 1, let sign = word.firstIndex(of: "£") else { return count }
        let before = word[..<sign], after = word[word.index(after: sign)...]
        let number = after.isEmpty ? before : after
        return !number.isEmpty && number.allSatisfy { $0.isNumber || ".,".contains($0) } ? 0 : 1
    }

    /// Four groups of four, or four, six and five, most of them digits. Nothing
    /// else is written like that but four years on a wall or a cup, so it need not
    /// pass the checksum, which one misread digit breaks.
    static func isGroupedLikeACard(_ text: String) -> Bool {
        let groups = text.split { " -".contains($0) }
        return [[4, 4, 4, 4], [4, 6, 5]].contains(groups.map(\.count))
            && groups.joined().allSatisfy {
                $0.isASCII && ($0.isLetter || $0.isNumber)
            }
            && groups.joined().count(where: \.isNumber) >= 10
            && !groups.allSatisfy(isAYear)
    }

    private static func isAYear(_ group: Substring) -> Bool {
        group.count == 4 && Int(group).map((1_800...2_100).contains) ?? false
    }

    /// A card's number over several lines, or with other words in its line. Each
    /// piece may be anything by itself, so together they have to pass the checksum.
    static func holdsACardInPieces(_ lines: [RecognizedTextLine]) -> Bool {
        let written = lines.map { line in
            line.text.split { !($0.isLetter || $0.isNumber) }
        }
        // Between the pieces of a number over several lines stand other lines.
        let alone = lines.map(\.text).filter {
            $0.allSatisfy { $0.isASCII && $0.isNumber || " -".contains($0) }
        }.flatMap { $0.split { " -".contains($0) } }
        // The runners of a race wear many such pieces, and one in ten numbers passes. A card has
        // four of them.
        let isARace = Set(alone.filter { $0.count == 4 }).count > 4
        return (written + (isARace ? [] : [alone])).contains { groups in
            cardShapes.contains { shape in
                groups.indices.contains { start in
                    let piece = groups[start...].prefix(shape.count)
                    return piece.map(\.count) == shape
                        && isPaymentCard(piece.joined())
                }
            }
        }
    }

    /// A card that lies partly outside the picture, so that no digit can be checked:
    /// a line one short of four groups of four, or most of a number and the date on
    /// which a card runs out.
    static func showsMostOfACard(_ lines: [RecognizedTextLine]) -> Bool {
        let numbers: [[Substring]] = lines.map(\.text).filter {
            $0.allSatisfy { $0.isASCII && $0.isNumber || " -".contains($0) }
        }.map { line in line.split { " -".contains($0) }.filter { $0.count >= 3 } }
        // A year may be a piece of a number. Years alone are years.
        func isMore(_ groups: [Substring]) -> Bool {
            groups.contains { $0.count >= 4 && !isAYear($0) }
        }
        if numbers.contains(where: { line in
            [[3, 4, 4, 4], [4, 4, 4, 3]].contains(line.map(\.count)) && isMore(line)
        }) { return true }
        let pieces = numbers.joined().filter { $0.count >= 4 }
        return pieces.reduce(0) { $0 + $1.count } >= 11 && isMore(pieces)
            && lines.contains { namesAMonthOfAYear($0.text) }
    }

    /// 12/29, by itself or among words, and not as a part of 12/29/2024.
    static func namesAMonthOfAYear(_ text: String) -> Bool {
        text.split { !($0.isNumber || $0 == "/") }.contains { word in
            let parts = word.split(separator: "/", omittingEmptySubsequences: false)
            return parts.map(\.count) == [2, 2]
                && Int(parts[0]).map((1...12).contains) ?? false
        }
    }

    private static let cardShapes = [
        [4, 4, 4, 4], [4, 6, 5], [4, 6, 4], [4, 4, 4, 4, 3], [6, 13], [15], [16],
    ]
}
