import Foundation

/// A PHOTOGRAPH OF SOMEBODY'S PAPERS.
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
///  1. THE WRITING, when there was enough resolution to read it. The strip at
///     the foot of a passport and the number on a payment card are the only
///     text in a camera roll that identify themselves: one is padded with
///     chevrons, the other carries its own check digit.
///  2. THE PICTURE, always. Vision flags the frame as utility AND spreads its
///     paper labels across it. No single label is ever confident — a data page
///     reads `document 0.17, printed_page 0.15, handwriting 0.13` — which is
///     how it slid under every per-label bar here, so it is the SUM that is
///     asked. The utility flag is what keeps a flash-lit group photograph that
///     Vision half-reads as a document out of this.
///
/// Checked over five libraries of 300 to 15,000 items: beyond what the other
/// walls already catch, the picture arm takes a handful of frames, and every
/// one looked at was paper, a card, a slide, a menu or a shop shelf.
public enum PersonalDocument {
    static func isPresent(in signal: VisionSignals) -> Bool {
        if (signal.recognizedText ?? []).contains(where: {
            isMachineReadable($0.text) || isPaymentCard($0.text)
        }) { return true }
        guard signal.isUtility else { return false }
        return signal.sceneLabels.reduce(0) { sum, label in
            paper.contains(label.label) ? sum + label.confidence : sum
        } >= paperShare
    }

    /// These posts without the ones that show somebody's papers.
    ///
    /// A finished feed keeps its stories whatever is learned later, with this
    /// one exception: the writing on a frame may be read long after its post
    /// was made, when the original comes down from iCloud.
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

    /// A payment-card number: fifteen or sixteen digits and nothing else that
    /// satisfy the Luhn checksum every issuer uses. One arbitrary number in
    /// ten passes, which is why the length and the bareness are part of it.
    static func isPaymentCard(_ text: String) -> Bool {
        guard text.allSatisfy({ $0.isASCII && $0.isNumber || " -".contains($0) })
        else { return false }
        let digits = text.compactMap(\.wholeNumberValue)
        guard (15...16).contains(digits.count), (3...6).contains(digits[0])
        else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, item in
            guard item.offset % 2 == 1 else { return sum + item.element }
            let doubled = item.element * 2
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }
}
