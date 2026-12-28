import Foundation

/// The numbers behind `LetteredPicture.sign`.
///
/// Fitted on 27 December 2026 with a ridge regression: +1 for 1,400 pictures with writing
/// laid over them, in fifteen scripts, over the photographs of twelve invented people or
/// over drawn flowers and colours; -1 for 700 pictures cut the same way without any, among
/// them prints with a rim and photographs with the date or the line that a camera leaves,
/// and for 3,072 stills of the same people as they are. No real person's picture was used.
extension LetteredPicture {
    /// One for each number of Vision's print of a picture.
    static let weights = Array(fitted.dropLast())
    static let offset = fitted.last ?? 0

    private static let fitted = FeaturePrint(
        halves: Data(base64Encoded: written) ?? Data()
    ).values

    /// 768 weights and the offset, two bytes each, in base64.
    private static let written = """
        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
        """
}
