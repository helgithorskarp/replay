import Foundation

/// Whether a frame is one of the library's own photographs, decided from provenance
/// alone, never from what is in it.
///
/// Only where the file came from is asked. Looking at pixels does not tell a
/// saved press photograph or a forwarded picture from a family photograph, so
/// this must not learn what a meme looks like.
///
/// It gates which words may be spoken: text read off a photograph can reach a
/// caption (`RecognizedTextGate`), and the words on somebody else's picture are
/// specific, confident and wrong. It is not a junk filter; `CoreDedupePolicy`
/// and `JunkProbe` decide what ships. The one exception is
/// `PostVerdict.declinesAsAcquiredSolo`, which refuses a post that is a single
/// saved frame with nobody in it at real frame scale. It is confined to solo
/// posts because applied to every frame it removes real photographs.
public enum SavedContentProvenance {
    public enum Verdict: String, Codable, Hashable, Sendable {
        /// The file's own metadata says it was saved from somewhere else.
        case saved
        /// No provenance evidence either way. Most headerless files arrived by
        /// AirDrop or a messaging app and are real memories, so missing metadata
        /// alone convicts nothing.
        case unknown
        /// A camera wrote this file.
        case ownCamera

        /// Whether the words in this frame may describe the reader's day.
        ///
        /// `unknown` passes: quoting only what carries a camera header would also
        /// silence the photographs friends send.
        public var mayDescribe: Bool { self != .saved }
    }

    /// Pixel dimensions that some still in this library provably came out of a
    /// camera at.
    ///
    /// A saved, cropped or re-exported photograph tends to land on a size the
    /// library's own cameras never write. The set is built from the library, so
    /// it follows whatever handsets the roll holds. Stills only: video shapes
    /// such as 1920x1080 are also screen shapes, and admitting them could only
    /// excuse a saved still.
    public struct CameraShapes: Sendable {
        private let sizes: Set<Int>
        /// How many camera-attested frames the set was built from. Below the floor
        /// the dimension test is switched off.
        public let sampleCount: Int
        private static let minimumSample = 200

        /// A Live Photo's still comes off the stills sensor, so its shape belongs
        /// in the set. A video's does not.
        static func isStill(_ mediaType: MediaType) -> Bool {
            switch mediaType {
            case .photo, .livePhoto: return true
            case .video: return false
            }
        }

        public init(assets: [AssetRecord]) {
            var seen: Set<Int> = []
            var attested = 0
            for asset in assets
            where asset.provenance.headerAttested
                && Self.isStill(asset.mediaType) {
                attested += 1
                seen.insert(Self.key(asset.pixelWidth, asset.pixelHeight))
            }
            self.sizes = seen
            self.sampleCount = attested
        }

        /// Orientation-independent: a portrait and a landscape frame off the
        /// same sensor are one shape.
        private static func key(_ width: Int, _ height: Int) -> Int {
            let long = max(width, height), short = min(width, height)
            return long &* 100_000 &+ short
        }

        public var isUsable: Bool { sampleCount >= Self.minimumSample }

        public func produced(_ asset: AssetRecord) -> Bool {
            guard isUsable else { return true }
            return sizes.contains(Self.key(asset.pixelWidth, asset.pixelHeight))
        }
    }

    public static func verdict(
        for asset: AssetRecord,
        shapes: CameraShapes? = nil
    ) -> Verdict {
        let provenance = asset.provenance
        // Stated by the system, not inferred: screenshots, screen recordings,
        // web saves and imports. `ProvenanceVerdict` owns that list.
        if provenance.statesAcquisition { return .saved }
        // A camera header settles it the other way.
        if provenance.headerAttested { return .ownCamera }
        // Headerless and a size no camera in this library produced.
        //
        // The shape test filters little on its own, since crops and screen-sized
        // files rarely match a sensor shape. The narrowness comes from requiring
        // the header to have been read and found absent. An unread header is not
        // estimated here: the shape set is built from attested stills, so it shrinks
        // when headers are unread, and ordinary photographs would start to be
        // convicted. Unknown is never convicted.
        if provenance.headerProvenAbsent,
           let shapes, shapes.isUsable, !shapes.produced(asset),
           asset.mediaType == .photo {
            return .saved
        }
        return .unknown
    }

    /// The same answer for a caller that only needs the yes or no.
    public static func mayDescribe(
        _ asset: AssetRecord,
        shapes: CameraShapes? = nil
    ) -> Bool {
        verdict(for: asset, shapes: shapes).mayDescribe
    }
}
