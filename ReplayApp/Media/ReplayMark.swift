import Foundation
import ImageIO

/// How the app knows a picture it made itself.
///
/// A shared page is a collage of photographs the library already holds. Saved
/// back to Photos it looks like a new picture taken today, and the feed would
/// tell the same story again as a photograph of itself. So a page says who
/// made it, in the one field of a file that means exactly that.
enum ReplayMark {
    static let software = Wordmark.name
    /// Pages shared before the app had this name are still in people's libraries.
    private static let names: Set = [software, "Replay"]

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
        return (tiff?[kCGImagePropertyTIFFSoftware] as? String).map(names.contains) ?? false
    }

    /// Whether the app drew this picture, by what Photos knows of it without its file, which
    /// may lie in iCloud. A single photograph that was shared has the name too, and is
    /// somebody's own. So it also has to be exactly as large as a page or a post is drawn (the
    /// earth is as large as a post), to have no place, and to end as they do: a shared
    /// photograph ends in "jpeg".
    static func isDrawn(named name: String, width: Int, height: Int, isPlaced: Bool) -> Bool {
        let post = (SharedPost.glass.width * SharedPost.scale, SharedPost.glass.height * SharedPost.scale)
        return !isPlaced && isNamed(name) && name.lowercased().hasSuffix(".jpg")
            && (ExportService.isAsLargeAsAPage(width: width, height: height)
                || (Double(width), Double(height)) == post)
    }

    /// The name a shared file leaves with: "Manstu 2025-07-04.jpg", or
    /// "Manstu 2025-07-04 03.jpg" for one of several. Some apps drop the note
    /// inside a file and keep its name. A photograph or a clip that was shared
    /// has the name too, but also its camera, so the name only counts for a
    /// file without one. See `isDrawn` for one that nobody has opened.
    static func isNamed(_ filename: String) -> Bool {
        filename.wholeMatch(
            of: /(?i)(?:Manstu|Replay)( \d{4}-\d{2}-\d{2})?( \d{2,})?( ?\(\d+\))?\.(jpe?g|mov|mp4|m4v)/
        ) != nil
    }
}
