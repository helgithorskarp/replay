import Foundation
import ImageIO

/// How Replay knows a picture it made itself.
///
/// A shared page is a collage of photographs the library already holds. Saved
/// back to Photos it looks like a new picture taken today, and the feed would
/// tell the same story again as a photograph of itself. So a page says who
/// made it, in the one field of a file that means exactly that.
enum ReplayMark {
    static let software = "Replay"

    /// What a page's file is written with. The orientation is there because
    /// ImageIO writes no name at all without it. A drawn page is upright.
    static var properties: [CFString: Any] {
        [kCGImagePropertyTIFFDictionary: [
            kCGImagePropertyTIFFSoftware: software,
            kCGImagePropertyTIFFOrientation: 1,
        ] as [CFString: Any]]
    }

    static func isPresent(in properties: [CFString: Any]) -> Bool {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        return tiff?[kCGImagePropertyTIFFSoftware] as? String == software
    }

    /// The name a shared file leaves with: "Replay 2025-07-04.jpg", or
    /// "Replay 2025-07-04 03.jpg" for one of several. Some apps drop the note
    /// inside a file and keep its name. A photograph or a clip that was shared
    /// has the name too, but also its camera, so the name only counts for a
    /// file without one.
    static func isNamed(_ filename: String) -> Bool {
        filename.wholeMatch(
            of: /(?i)Replay( \d{4}-\d{2}-\d{2})?( \d{2,})?( ?\(\d+\))?\.(jpe?g|mov|mp4|m4v)/
        ) != nil
    }
}
