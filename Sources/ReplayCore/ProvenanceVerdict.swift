import Foundation

/// Where this file came from, derived once from the record alone.
///
/// Junk is decided by provenance: a file acquired from a screen is junk, and
/// anything else is at worst unsure. Every wall, `AssetCopies`,
/// `SavedContentProvenance`, `PostVerdict` and the post builder read this one
/// derivation, through `AssetRecord.provenance`, so they cannot disagree about
/// the tri-state `hasCameraMetadata` (read and present, read and absent, or
/// never read) or about which source hints count as acquisition.
///
/// The three standings:
///
///  * `.stated`: the system says the file was acquired (screenshot flag, screen
///    recording, web save, computer import), or that a chat app edited what no camera
///    signed. Only this convicts on its own.
///  * `.attested`: the file carries a camera header, or is a Live Photo whose file
///    does not say otherwise.
///  * `.estimated`: nothing states anything, which is common when originals
///    are in iCloud and unread. `cameraConfidence` carries the library's own
///    prior (`CameraHeaderPrior`) if it has one.
///
/// A guess never convicts. `statesAcquisition`, `headerProvenAbsent` and
/// `attestsCapture` answer from stated or read evidence only; a caller that
/// leans on the estimate has to ask for it by name.
public struct ProvenanceVerdict: Hashable, Sendable {

    /// How much is known about where the file came from, not how junky it is.
    public enum Standing: String, Hashable, Sendable, Codable {
        /// The system states acquisition. Positive evidence of a screen.
        case stated
        /// The file names its lens, or its shape only a camera makes.
        case attested
        /// Nobody has said anything; only the roll's own prior speaks.
        case estimated
    }

    /// Every fact that went into the standing, so a verdict can be explained. A
    /// bitmask because this is built inside a pairwise loop in
    /// `AssetCopies.fileRelation`.
    public struct Evidence: OptionSet, Hashable, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }

        /// The OS marked this a screenshot.
        public static let screenshotFlag = Evidence(rawValue: 1 << 0)
        /// A screen recording — a screenshot that moves.
        public static let screenRecordingHint = Evidence(rawValue: 1 << 1)
        /// PNG/WebP/GIF stills, which no camera writes.
        public static let savedFromWebHint = Evidence(rawValue: 1 << 2)
        /// Synced in from a computer.
        public static let importedHint = Evidence(rawValue: 1 << 3)
        /// The header names the camera that shot it.
        public static let cameraHeader = Evidence(rawValue: 1 << 4)
        /// A reader looked at the header and there was none. An answer.
        public static let headerReadAndAbsent = Evidence(rawValue: 1 << 5)
        /// Nobody has read the header. A question, never an answer.
        public static let headerUnread = Evidence(rawValue: 1 << 6)
        /// The still/clip pairing that a capture writes, and an app that makes wallpapers.
        public static let livePhotoPairing = Evidence(rawValue: 1 << 7)
        /// A GPS fix, written by a capture device with Location Services on.
        public static let captureCoordinate = Evidence(rawValue: 1 << 8)
        /// `CameraHeaderPrior` had something to say about the unread header.
        public static let rollHeaderPrior = Evidence(rawValue: 1 << 9)
        /// Replay drew it: a shared page that was saved back to Photos.
        public static let madeByReplayHint = Evidence(rawValue: 1 << 10)
        /// Edited in a chat app, and neither a camera, a place nor a heart says that the
        /// photograph below is meant.
        public static let putOnTop = Evidence(rawValue: 1 << 11)

        private static let ledger: [(Evidence, String)] = [
            (.screenshotFlag, "screenshotFlag"),
            (.screenRecordingHint, "screenRecordingHint"),
            (.savedFromWebHint, "savedFromWebHint"),
            (.importedHint, "importedHint"),
            (.madeByReplayHint, "madeByReplayHint"),
            (.putOnTop, "putOnTop"),
            (.cameraHeader, "cameraHeader"),
            (.headerReadAndAbsent, "headerReadAndAbsent"),
            (.headerUnread, "headerUnread"),
            (.livePhotoPairing, "livePhotoPairing"),
            (.captureCoordinate, "captureCoordinate"),
            (.rollHeaderPrior, "rollHeaderPrior"),
        ]

        /// The evidence list, in a stable order, for a report line.
        public var names: [String] {
            Self.ledger.filter { contains($0.0) }.map(\.1)
        }
    }

    public let standing: Standing
    public let evidence: Evidence
    /// P(a camera wrote this file's header), on `[0, 1]`.
    ///
    /// 1 or 0 when a reader answered, the library's own estimate when it did not,
    /// and nil when there is neither, which means no opinion.
    public let cameraConfidence: Double?

    /// On most phones nearly every photograph is a Live Photo, and nobody reads its header.
    /// The other half says as much. A wallpaper that moves has one too, but it is no larger
    /// than a screen and knows no place: that file has to be asked.
    private let isSignedByItsOtherHalf: Bool
    private static let livePhotoIsSigned = !RuleSwitches.isDisabled("provenance.livePhotoIsSigned")
    private static let putOnTopCounts = !RuleSwitches.isDisabled("provenance.putOnTop")
    /// More pixels than any phone's screen has, and fewer than its cameras make.
    private static let largerThanAScreen = 4_500_000
    /// As many as nearly nothing has but what a camera took.
    private static let asLargeAsACamera = 8_000_000

    /// A still that a camera took by all that is known without opening its file. Where the
    /// originals lie in iCloud that is most of a library, and the files that do get opened
    /// are the small ones without a place, which were mostly sent or saved.
    static func isProbablyACameras(_ asset: AssetRecord) -> Bool {
        let origin = asset.provenance
        return asset.mediaType != .video && !origin.headerWasRead && !origin.statesAcquisition
            && !asset.isExcusedForItsHeader
            && (asset.coordinate != nil
                || asset.pixelWidth * asset.pixelHeight >= asLargeAsACamera)
    }

    /// Whether what Photos keeps of the last edit (`PHAsset.adjustmentFormatIdentifier`)
    /// was written by a chat app. The editors for screenshots and for photographs are no
    /// sign: good pictures come out of both.
    public static func isOfAChatApp(_ format: String?) -> Bool {
        format?.hasPrefix("com.snapchat.") == true
    }

    /// The one derivation site. Everything else in the tree reads the
    /// accessors below.
    public init(_ asset: AssetRecord) {
        var evidence: Evidence = []
        if asset.isScreenshot { evidence.insert(.screenshotFlag) }
        if asset.sourceHints.contains(.screenRecording) {
            evidence.insert(.screenRecordingHint)
        }
        if asset.sourceHints.contains(.savedFromWeb) {
            evidence.insert(.savedFromWebHint)
        }
        if asset.sourceHints.contains(.imported) {
            evidence.insert(.importedHint)
        }
        if asset.sourceHints.contains(.madeByReplay) {
            evidence.insert(.madeByReplayHint)
        }
        if asset.wasEditedInAChatApp == true, asset.hasCameraMetadata == false,
           asset.coordinate == nil, !asset.isFavorite, Self.putOnTopCounts {
            evidence.insert(.putOnTop)
        }
        if asset.mediaType == .livePhoto { evidence.insert(.livePhotoPairing) }
        if asset.coordinate != nil { evidence.insert(.captureCoordinate) }

        let isSignedByItsOtherHalf = Self.livePhotoIsSigned && asset.mediaType == .livePhoto
            && asset.hasCameraMetadata == nil && !asset.isExcusedForItsHeader
            && (asset.coordinate != nil
                || asset.pixelWidth * asset.pixelHeight > Self.largerThanAScreen)
        self.isSignedByItsOtherHalf = isSignedByItsOtherHalf

        var confidence: Double?
        switch asset.hasCameraMetadata {
        case .some(true):
            evidence.insert(.cameraHeader)
            confidence = 1
        case .some(false) where asset.cameraHeaderLikelihood == nil:
            evidence.insert(.headerReadAndAbsent)
            confidence = 0
        case .some(false):
            // Missing where the library's own pictures lose theirs (`LostHeaders`):
            // the question is open again, and no estimate answers it for a camera.
            evidence.insert(.headerUnread)
            confidence = JunkProbe.headerWithheldValue
        case .none:
            evidence.insert(.headerUnread)
            if isSignedByItsOtherHalf {
                confidence = 1
            } else if let estimated = asset.cameraHeaderLikelihood {
                evidence.insert(.rollHeaderPrior)
                confidence = min(1, max(0, estimated))
            }
        }

        // Stated outranks attested: a screenshot can carry the header of the
        // photograph it shows, and EXIF must not argue the screen flag away.
        if !evidence.isDisjoint(
            with: [
                .screenshotFlag, .screenRecordingHint, .savedFromWebHint,
                .importedHint, .madeByReplayHint, .putOnTop,
            ]
        ) {
            self.standing = .stated
        } else if Self.attestsCapture(evidence) {
            self.standing = .attested
        } else {
            self.standing = .estimated
        }
        self.evidence = evidence
        self.cameraConfidence = confidence
    }

    // MARK: - Questions callers ask

    /// Whether anything says screen or saved, as opposed to merely failing to
    /// say camera.
    public var statesAcquisition: Bool { standing == .stated }

    /// A reader looked at the header and there was one, or it is a Live Photo. Never a guess.
    public var headerAttested: Bool {
        evidence.contains(.cameraHeader) || isSignedByItsOtherHalf
    }

    /// A reader looked at the header and there was none. This reading convicts,
    /// and an unread header deliberately does not satisfy it.
    public var headerProvenAbsent: Bool {
        evidence.contains(.headerReadAndAbsent)
    }

    /// Whether anybody has answered the header question at all. The
    /// denominator of every attestation norm in the tree.
    public var headerWasRead: Bool { fileWasOpened || isSignedByItsOtherHalf }

    /// Whether somebody looked into the file itself.
    var fileWasOpened: Bool { !evidence.contains(.headerUnread) }

    /// A GPS fix from the capture device.
    public var hasCaptureCoordinate: Bool {
        evidence.contains(.captureCoordinate)
    }

    /// The file itself vouches for a capture: a camera header, or the pairing of a Live
    /// Photo, unless somebody looked and its header names no camera.
    public var attestsCapture: Bool { Self.attestsCapture(evidence) }

    private static func attestsCapture(_ evidence: Evidence) -> Bool {
        evidence.contains(.cameraHeader)
            || evidence.contains(.livePhotoPairing) && !evidence.contains(.headerReadAndAbsent)
    }

    /// The same question with the library's prior admitted at a bar the caller
    /// names. It can only vouch for a file, never accuse it, so `bar` is high.
    /// It matters when most headers are unread.
    public func attestsCapture(vouchingAt bar: Double) -> Bool {
        if attestsCapture { return true }
        guard !headerWasRead, let cameraConfidence else { return false }
        return cameraConfidence >= bar
    }

    /// Two files whose provenance answers differ. An unread header is not the
    /// same as a proven-absent one, so a split needs two answers that actually
    /// disagree.
    public static func answersDiffer(
        _ lhs: ProvenanceVerdict,
        _ rhs: ProvenanceVerdict
    ) -> Bool {
        if lhs.statesAcquisition != rhs.statesAcquisition { return true }
        return (lhs.attestsCapture && rhs.headerProvenAbsent)
            || (rhs.attestsCapture && lhs.headerProvenAbsent)
    }

    /// A one-line explanation, for a diagnostic that has to say why.
    public var report: String {
        let confidence = cameraConfidence
            .map { String(format: "%.2f", $0) } ?? "—"
        return "\(standing.rawValue) camera=\(confidence)"
            + " [\(evidence.names.joined(separator: " "))]"
    }
}

extension AssetRecord {
    /// Where this file came from, derived from the record and nothing else.
    ///
    /// Computed rather than stored, so it cannot fall out of step with the fields
    /// it is made of. The estimate it reads is stamped once, in
    /// `ReplayPipelineInput.normalized()`.
    public var provenance: ProvenanceVerdict { ProvenanceVerdict(self) }

    /// This record with the header as it was found, for a rule that keeps the doubt
    /// `LostHeaders` takes from a picture that stands by itself.
    var asFound: AssetRecord {
        guard hasCameraMetadata != nil, cameraHeaderLikelihood != nil else { return self }
        var copy = self
        copy.cameraHeaderLikelihood = nil
        return copy
    }

    /// Whether its file was opened and names no camera, and `LostHeaders` holds that against
    /// nobody. Only it leaves these two values, so that what was opened is not taken for
    /// something that nobody has asked.
    var isExcusedForItsHeader: Bool {
        cameraHeaderLikelihood == JunkProbe.headerWithheldValue
            || cameraHeaderLikelihood == LostHeaders.ofAFormerPhone
    }

    /// This record as if nobody had looked for a header, with what is thought of it.
    func withHeaderUnread(
        _ likelihood: Double = JunkProbe.headerWithheldValue
    ) -> AssetRecord {
        var copy = self
        copy.hasCameraMetadata = nil
        copy.cameraHeaderLikelihood = likelihood
        return copy
    }
}
