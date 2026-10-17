import Foundation

/// Whether a frame is the owner's own photograph, decided from PROVENANCE
/// alone — never from what is in it.
///
/// The owner's rule, stated on 2026-08-05 and quoted because it is the whole
/// specification: *"we can NOT generalize semantic meaning in pictures. If it
/// looks like junk / is an external picture saved somewhere — a meme, a
/// footballer — then it's junk. If not, we are UNSURE."*
///
/// So this asks where the file came from and nothing else. It does not know
/// what a meme looks like, and it must not learn: the learned probe convicts
/// FUT screens at 0.99 and scored an annotated WhatsApp forward 0.244 and a
/// press photograph 0.228 — it did not fail to condemn those, it
/// affirmatively vouched for them. Two of the three saved images that reached
/// a full page in the shipped feed contain people, and no model looking at
/// pixels has yet told them from a family photograph.
///
/// WHAT THIS GATES. A describer reads a photograph and reports what it sees,
/// with no idea whose life it is. Run without a gate it described a TikTok of
/// strangers' dogs, a Fortnite screenshot and a Mr Bean press still as his
/// own day. A description of somebody else's picture is worse than no
/// description, because it is specific and confident and wrong.
///
/// WHAT THIS IS NOT. It is not a junk wall. `CoreDedupePolicy` and
/// `JunkProbe` decide what ships; this mostly decides what may be SPOKEN
/// about. A frame can be perfectly worth showing and still be one this refuses
/// to describe — a picture a friend sent him is a real memory, and the
/// sentence "a man in a Manchester United shirt holds a trophy" over it is a
/// claim about his afternoon that nobody can support.
///
/// WITH ONE EXCEPTION, ADDED 2026-08-14, and it is narrow on purpose.
/// `PostVerdict.declinesAsAcquiredSolo` consults this verdict to refuse a post
/// that is ONE frame with nobody in it at real frame scale. That is a decision
/// about what ships, so it is named here rather than left for someone to find
/// at the call site. It exists because the learned probe scored a saved press
/// photograph of a racing driver 0.2268 against a 0.30 keep bar and the wall's
/// rescue clause returned before any provenance wall ran — the probe reads
/// pixels, and this reads where the file came from, so a vouch from the one is
/// not evidence against the other. The exception is confined to solo posts
/// because measurement said so: applied to every frame it moved 37 shipped
/// photographs on the owner's own roll, and they were his dogs and his
/// landscapes.
public enum SavedContentProvenance {
    public enum Verdict: String, Codable, Hashable, Sendable {
        /// The file's own metadata says it was saved from somewhere else.
        case saved
        /// No provenance evidence either way. This is the owner's "UNSURE",
        /// and it is the majority: 2,112 of 4,585 stills in the measured roll
        /// carry no camera header, and 15 of the 17 headerless single-frame
        /// heroes are hand-labelled memories. Headerless means AirDrop and
        /// WhatsApp far more often than it means download.
        case unknown
        /// A camera wrote this file.
        case ownCamera

        /// Whether a describer may be pointed at this frame.
        ///
        /// `unknown` passes. The alternative — describe only what carries a
        /// camera header — would silence roughly half the roll to catch the
        /// handful this already catches by provenance, and it would silence
        /// exactly the photographs friends took of him.
        public var mayDescribe: Bool { self != .saved }
    }

    /// Pixel dimensions that some frame in this library provably came out of
    /// a camera at.
    ///
    /// The brief calls this "dimensions no camera in the roll produces", and
    /// it is the one screenshot tell that survives a re-encode: a photograph
    /// saved from an app, cropped by a share sheet or exported by a website
    /// lands on a size the owner's own cameras never write. Built from the
    /// library rather than hard-coded, because the answer is different for
    /// every roll and a fixed list of iPhone resolutions goes stale with the
    /// next handset.
    ///
    /// STILLS ONLY, AND THE MEASUREMENT THAT SAYS WHY (2026-08-14). The set
    /// used to be built from every camera-attested asset, which quietly put
    /// the VIDEO sensor's shapes into a vocabulary that is only ever consulted
    /// about a still. That is a category error with a direction: a camcorder
    /// shape can only ever EXCUSE a still, never convict one. On the owner's
    /// evening roll it admitted 2816x1584, 1920x1440 and 1920x1080 — and
    /// 1920x1080 is the shape of a phone screen as often as it is the shape of
    /// anything a camera wrote, so a headerless 1080x1920 still read as
    /// camera-produced on the strength of a clip. Restricting the vocabulary
    /// to attested stills leaves 283 frames and 13 shapes on that roll, still
    /// clear of `minimumSample`, and convicts 2 more headerless stills: one
    /// rides inside a three-frame post and one ships nowhere, so no post on
    /// the feed changes — the whole effect is that two screen-shaped files
    /// stop being describable, which is what this gate is for.
    public struct CameraShapes: Sendable {
        private let sizes: Set<Int>
        /// How many camera-attested frames the set was built from. Below a
        /// floor the set is not evidence of anything and the dimension test
        /// is switched off rather than guessed at.
        public let sampleCount: Int
        private static let minimumSample = 200

        /// A Live Photo is a still with a clip stapled to it: the pixels the
        /// library shows come off the stills sensor, so its shape belongs in
        /// the vocabulary. `video` does not.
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
        // Stated by the system, not inferred. A screenshot is a picture of a
        // screen by definition and a screen recording is the same thing
        // moving; `savedFromWeb` is PNG/WebP/GIF stills, which no camera
        // writes; `imported` is synced in from a computer. The fourth
        // hand-copy of that disjunction lived here; it reads
        // `ProvenanceVerdict` now, and gains `.imported` and every future
        // `SourceHint` automatically instead of by a fourth edit.
        if provenance.statesAcquisition { return .saved }
        // A camera header settles it the other way.
        if provenance.headerAttested { return .ownCamera }
        // Headerless AND a size no camera in this library ever produced.
        //
        // WHAT THE CONJUNCT ACTUALLY BUYS, MEASURED 2026-08-14 — because the
        // comment that stood here claimed a safeguard the numbers do not
        // support, and a WHY that is false is worse than none. On the owner's
        // 15,445-asset evening roll the shape test convicts 413 of the 419
        // headerless stills, or 99%: for anything that reaches this line,
        // `saved` is very nearly a synonym for "the OS said no camera header".
        // The shape half is doing almost no filtering, and the reason is that
        // the camera vocabulary is 13 full-sensor shapes while every acquired
        // file is screen-sized or cropped — CROPPING ALONE lands on a shape no
        // camera writes.
        //
        // The conjunct stays anyway, and stays first, because the load-bearing
        // word is HEADERLESS-BY-STATEMENT. `hasCameraMetadata` is nil for
        // 14,504 of those assets and false for only 559; nil never reaches
        // here. The narrowness is in how rarely the OS states the absence, not
        // in the shape set — and the two consumers are narrow for their own
        // reasons: the describer only declines to SPEAK, and
        // `PostVerdict.declinesAsAcquiredSolo` only refuses a page held by ONE
        // frame with nobody in it. A future reader tempted to lean this
        // verdict harder — to drop the solo confinement, say — should read
        // that 99% first and know exactly what they would be leaning on.
        //
        // AND IT IS WHY THIS ANSWERS `.unknown` FOR MOST OF A REAL PHONE, ON
        // PURPOSE — the one place the 0820 provenance wave deliberately did
        // NOT do what the audit asked, with the measurement that says why.
        //
        // `headerProvenAbsent` is a READ answer. The device reads about a
        // fifth of a roll and leaves the rest — and every video — unread, so
        // on his own library this arm is nearly silent, and the audit proposed
        // consulting `CameraHeaderPrior` for the unread ones to wake it up.
        // Measured on `library-bloom`, admitting an estimated header at the
        // rescue bar:
        //
        //   * as the roll ships (all 15,446 headers read): +1 still.
        //   * with the device's own unread pattern (81% unread,
        //     `REPLAY_HEADER_NIL_FRACTION=0.81`): **+2,125 stills**.
        //
        // The reason is the arm's OTHER half. `CameraShapes` is built from
        // ATTESTED stills, so when attestation falls the vocabulary falls with
        // it — 204 shapes become 51 — and ordinary photographs start landing
        // outside a camera vocabulary that has simply stopped being able to
        // describe the camera. An arm that is silent on the library where you
        // can check it and convicts two thousand memories on the phone where
        // you cannot is not a stricter wall; it is an unmeasurable one.
        //
        // So the conservative reading stands, and it is the doctrine rather
        // than timidity: this verdict SILENCES a describer and REFUSES a page,
        // the prior's own contract says it is "evidence, never a verdict … a
        // guess never sends a frame to the wall", and the frames in question
        // are UNSURE — which is never convicted. The consumers that may lean
        // on the estimate ask for it BY NAME (`condemnBar`'s ramp, the rescue
        // qualification, the download-session vouch), and not one of them
        // condemns on it.
        if provenance.headerProvenAbsent,
           let shapes, shapes.isUsable, !shapes.produced(asset),
           asset.mediaType == .photo {
            return .saved
        }
        return .unknown
    }

    /// Convenience for the describer's caller.
    public static func mayDescribe(
        _ asset: AssetRecord,
        shapes: CameraShapes? = nil
    ) -> Bool {
        verdict(for: asset, shapes: shapes).mayDescribe
    }
}
