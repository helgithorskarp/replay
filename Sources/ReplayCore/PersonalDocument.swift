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
///
/// Beyond what the other walls catch, the picture arm takes only a few frames:
/// paper, cards, slides, menus, shop shelves.
public enum PersonalDocument {
    static func isPresent(in signal: VisionSignals) -> Bool {
        if isWritten(in: signal.recognizedText ?? []) { return true }
        guard signal.isUtility else { return false }
        return signal.sceneLabels.reduce(0) { sum, label in
            paper.contains(label.label) ? sum + label.confidence : sum
        } >= paperShare
    }

    /// Whether these words are a passport's strip or a card's number, also when
    /// some of it was misread: a blurred strip, a card on its side.
    public static func isWritten(in lines: [RecognizedTextLine]) -> Bool {
        if lines.contains(where: {
            isMachineReadable($0.text) || isPaymentCard($0.text)
        }) { return true }
        guard !RuleSwitches.isDisabled("wall.misreadPapers") else { return false }
        return lines.contains {
            isMisreadStrip($0.text) || isGroupedLikeACard($0.text)
        } || holdsACardInPieces(lines) || showsMostOfACard(lines)
    }

    /// These posts without the ones that show somebody's papers.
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
        return queue.filter { post in
            !post.orderedAssetIDs.contains {
                signals[$0].map(isPresent) ?? false
            }
        }
    }

    private static let paper: Set<String> = [
        "document", "printed_page", "handwriting", "ticket", "receipt",
        "envelope", "passport", "id_card", "credit_card"
    ]
    private static let paperShare = 0.30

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
        if run.count >= 20, run.count(where: isFiller) >= 3,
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
        return (written + [alone]).contains { groups in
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
    private static func namesAMonthOfAYear(_ text: String) -> Bool {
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
