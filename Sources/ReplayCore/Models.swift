import Foundation

// MARK: - Library inputs

public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum MediaType: String, Codable, CaseIterable, Sendable {
    case photo
    case video
    case livePhoto
}

public enum SourceHint: String, Codable, CaseIterable, Sendable {
    case savedFromWeb
    case shared
    case screenRecording
    case imported
}

public struct AssetRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: String { stableID }
    public var stableID: String
    public var creationDate: Date
    public var coordinate: Coordinate?
    /// An IANA identifier read from capture metadata when available. Core falls
    /// back to the configured device timezone and never performs geocoding.
    public var timeZoneIdentifier: String?
    public var mediaType: MediaType
    public var duration: TimeInterval
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var isFavorite: Bool
    public var isScreenshot: Bool
    public var burstID: String?
    public var sourceHints: Set<SourceHint>
    /// Whether the file's own header names the camera that shot it — EXIF
    /// Make for stills, the QuickTime make/model keys for video. Measured on
    /// a fully labelled four-year roll this is the strongest single junk
    /// signal there is: 96% of headerless photos and 91% of headerless
    /// videos were clutter (saves, downloads, re-encodes), against 55%/28%
    /// with a header. It is evidence, never a verdict — AirDropped and
    /// messaged photographs from friends lose their headers too, and those
    /// are some of the best memories in a roll. `nil` means not yet read;
    /// consumers must treat that as unknown, not as absent.
    public var hasCameraMetadata: Bool?
    /// P(the original names a camera), estimated from provenance the Photos
    /// database can answer without the original file — see `CameraHeaderPrior`.
    /// Filled once per pass at the pipeline's mouth for assets whose header is
    /// genuinely unknown, and read by exactly one consumer: the junk probe's
    /// camera-header feature, in place of the midpoint it used to assume.
    ///
    /// Deliberately NOT persisted (it is absent from `CodingKeys`). It is a
    /// derivation from this pass's inputs, not a fact about the asset, and a
    /// guess written into the index beside a measured field is how a stale
    /// number outlives the evidence that produced it. It is also never
    /// promoted into `hasCameraMetadata`: every rule that CONVICTS on a
    /// missing header must keep reading `nil`.
    public var cameraHeaderLikelihood: Double?

    /// Explicit so `cameraHeaderLikelihood` stays out of the persisted index.
    /// Every other stored property is listed; adding one without listing it
    /// here silently drops it from the checkpoint.
    private enum CodingKeys: String, CodingKey {
        case stableID, creationDate, coordinate, timeZoneIdentifier, mediaType
        case duration, pixelWidth, pixelHeight, isFavorite, isScreenshot
        case burstID, sourceHints, hasCameraMetadata
    }

    /// A FIELD ADDED HERE MAY NEVER COST A USER THEIR INDEX.
    ///
    /// Swift's synthesized decoder throws on a missing key rather than
    /// falling back to a property's default, so ONE non-Optional addition to
    /// this struct would fail to decode every index already on a phone. The
    /// consequence is not hypothetical: `AppPersistence.load()` answers an undecodable
    /// index by quarantining it and handing back a virgin state, so the
    /// addition would silently cost every existing install its whole roll —
    /// hours of Vision — on the install that shipped it. The rule this
    /// enforces is at `PersistedReplayState.init(from:)`.
    ///
    /// So every field that HAS a sensible default is read with
    /// `decodeIfPresent` and given exactly the default the memberwise
    /// initialiser gives it. Only the two facts that make a record a record
    /// — the identity and the moment — are required, because a record
    /// missing those is not an older record, it is garbage.
    ///
    /// This tolerates a MISSING key only. `decodeIfPresent` still throws when
    /// the key is present with the wrong type, which is corruption rather
    /// than age and belongs in the recovery path, not defaulted over.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stableID = try container.decode(String.self, forKey: .stableID)
        creationDate = try container.decode(Date.self, forKey: .creationDate)
        coordinate = try container.decodeIfPresent(
            Coordinate.self, forKey: .coordinate
        )
        timeZoneIdentifier = try container.decodeIfPresent(
            String.self, forKey: .timeZoneIdentifier
        )
        mediaType = try container.decodeIfPresent(
            MediaType.self, forKey: .mediaType
        ) ?? .photo
        duration = try container.decodeIfPresent(
            TimeInterval.self, forKey: .duration
        ) ?? 0
        pixelWidth = try container.decodeIfPresent(
            Int.self, forKey: .pixelWidth
        ) ?? 3024
        pixelHeight = try container.decodeIfPresent(
            Int.self, forKey: .pixelHeight
        ) ?? 4032
        isFavorite = try container.decodeIfPresent(
            Bool.self, forKey: .isFavorite
        ) ?? false
        isScreenshot = try container.decodeIfPresent(
            Bool.self, forKey: .isScreenshot
        ) ?? false
        burstID = try container.decodeIfPresent(String.self, forKey: .burstID)
        sourceHints = try container.decodeIfPresent(
            Set<SourceHint>.self, forKey: .sourceHints
        ) ?? []
        hasCameraMetadata = try container.decodeIfPresent(
            Bool.self, forKey: .hasCameraMetadata
        )
        // Never persisted; see the property's own note.
        cameraHeaderLikelihood = nil
    }

    public init(
        stableID: String,
        creationDate: Date,
        coordinate: Coordinate? = nil,
        timeZoneIdentifier: String? = nil,
        mediaType: MediaType = .photo,
        duration: TimeInterval = 0,
        pixelWidth: Int = 3024,
        pixelHeight: Int = 4032,
        isFavorite: Bool = false,
        isScreenshot: Bool = false,
        burstID: String? = nil,
        sourceHints: Set<SourceHint> = [],
        hasCameraMetadata: Bool? = nil
    ) {
        self.stableID = stableID
        self.creationDate = creationDate
        self.coordinate = coordinate
        self.timeZoneIdentifier = timeZoneIdentifier
        self.mediaType = mediaType
        self.duration = duration
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isFavorite = isFavorite
        self.isScreenshot = isScreenshot
        self.burstID = burstID
        self.sourceHints = sourceHints
        self.hasCameraMetadata = hasCameraMetadata
        self.cameraHeaderLikelihood = nil
    }

    public var pixelArea: Int {
        let result = pixelWidth.multipliedReportingOverflow(by: pixelHeight)
        return result.overflow ? .max : max(0, result.partialValue)
    }
}

public struct NormalizedRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = NormalizedRect(x: 0, y: 0, width: 1, height: 1)
}

public struct SceneLabel: Codable, Hashable, Sendable {
    public var label: String
    public var confidence: Double

    public init(_ label: String, confidence: Double) {
        self.label = label.lowercased()
        self.confidence = confidence
    }
}

public struct VideoFrameSignal: Codable, Hashable, Sendable {
    public var time: TimeInterval
    public var aestheticScore: Double
    public var isUtility: Bool
    public var faceRects: [NormalizedRect]
    public var sceneLabels: [SceneLabel]
    public var featureVector: [Double]
    /// Optional so checkpoints written before text analysis was introduced
    /// remain decodable. New App analyses always populate both text fields.
    public var textRegionCount: Int?
    public var textRegionCoverage: Double?

    /// Missing keys default, for the reason written at
    /// `VisionSignals.init(from:)` — and this type is the reason that rule
    /// cannot stop at the top level. It carries the same accumulating fields
    /// as `VisionSignals` (the text pair above was itself an addition), it
    /// sits INSIDE the signals map, and a strict field here makes the entire
    /// map undecodable exactly as a strict field there would. `time` stays
    /// required: it is which frame this is.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try container.decode(TimeInterval.self, forKey: .time)
        aestheticScore = try container.decodeIfPresent(
            Double.self, forKey: .aestheticScore
        ) ?? 0
        isUtility = try container.decodeIfPresent(
            Bool.self, forKey: .isUtility
        ) ?? false
        faceRects = try container.decodeIfPresent(
            [NormalizedRect].self, forKey: .faceRects
        ) ?? []
        sceneLabels = try container.decodeIfPresent(
            [SceneLabel].self, forKey: .sceneLabels
        ) ?? []
        featureVector = try container.decodeIfPresent(
            [Double].self, forKey: .featureVector
        ) ?? []
        textRegionCount = try container.decodeIfPresent(
            Int.self, forKey: .textRegionCount
        )
        textRegionCoverage = try container.decodeIfPresent(
            Double.self, forKey: .textRegionCoverage
        )
    }

    public init(
        time: TimeInterval,
        aestheticScore: Double,
        isUtility: Bool,
        faceRects: [NormalizedRect] = [],
        sceneLabels: [SceneLabel] = [],
        featureVector: [Double] = [],
        textRegionCount: Int? = nil,
        textRegionCoverage: Double? = nil
    ) {
        self.time = time
        self.aestheticScore = aestheticScore
        self.isUtility = isUtility
        self.faceRects = faceRects
        self.sceneLabels = sceneLabels
        self.featureVector = featureVector
        self.textRegionCount = textRegionCount.map { max(0, $0) }
        self.textRegionCoverage = textRegionCoverage.map {
            min(1, max(0, $0))
        }
    }
}

/// One line of text Vision read out of one frame, with the confidence its own
/// top candidate carried.
///
/// The confidence is kept because it is the whole admission argument. Measured
/// over every delivered frame of the shipped feed, `conf == 1.0` and `conf ==
/// 0.5` are two different populations: the 1.0 lines include `WELCOME TO THE
/// THEATRE OF DREAMS`, `R&DE STANFORD DINING` and `SUPER`/`NINTENDO`/`WORLD`,
/// and the 0.5 lines include `JALFSTÆDISFLOKKUR` — a misread of an Icelandic
/// party banner that a previous build printed as a headline. A reader that
/// throws the confidence away cannot tell those apart.
public struct RecognizedTextLine: Codable, Hashable, Sendable {
    public var text: String
    public var confidence: Double

    public init(text: String, confidence: Double) {
        self.text = text
        self.confidence = min(1, max(0, confidence))
    }
}

public struct VisionSignals: Codable, Hashable, Sendable {
    public var assetID: String
    /// Normalized to 0...1 by the App adapter.
    public var aestheticScore: Double
    public var isUtility: Bool
    public var faceRects: [NormalizedRect]
    public var sceneLabels: [SceneLabel]
    /// A normalized synthetic or Vision-derived vector used only for distance.
    public var featureVector: [Double]
    public var videoFrames: [VideoFrameSignal]
    /// Bounding-box statistics from Vision text detection. They deliberately
    /// record geometry, never recognized text, preserving Replay's privacy
    /// boundary while distinguishing a small real-world sign from a screen,
    /// document, or text-heavy meme.
    public var textRegionCount: Int?
    public var textRegionCoverage: Double?

    /// One plain sentence about what is visible in this frame, written from
    /// the pixels by the on-device vision model AT INDEX TIME.
    ///
    /// It lives here, beside the classifier's labels, rather than being
    /// fetched when a caption is written, and that is the whole change. On
    /// the device feed the owner actually read, the describer was called
    /// per-post from `captionPost` after the feed already existed, behind a
    /// 480 MB download that only started once there was something to caption:
    /// eleven of the twelve captions it produced landed at positions 187 and
    /// beyond, behind the reader. A per-asset field computed once during
    /// indexing and persisted is available to the caption writer, to ranking,
    /// to the offline harness and to the renderer — none of which could see
    /// it before — and is paid for once ever rather than on every launch.
    ///
    /// `nil` means not described, which is a normal state and never an error:
    /// no model resident, a frame the provenance gate refused
    /// (`SavedContentProvenance`), or an index written before this field
    /// existed. Optional so those checkpoints keep decoding.
    ///
    /// It is EVIDENCE, not copy. Nothing may put this string in front of the
    /// reader; `SceneDescriptionReader` extracts a noun from it and the
    /// template engine writes the sentence. The measurement behind that rule
    /// is in `SceneDescriptionReader`'s own documentation.
    public var sceneDescription: String?

    /// What Vision's `VNRecognizeTextRequest` READ in this frame, at index
    /// time, beside the labels and the faces.
    ///
    /// THIS MOVES A PRIVACY BOUNDARY AND THE MOVE IS DELIBERATE.
    /// `textRegionCount`/`textRegionCoverage` above record only geometry, and
    /// their comment says so; this records the words. It stays on device, it
    /// is never sent anywhere (this package makes no network calls at all),
    /// and it exists because the owner asked for captions that "point out
    /// stuff IN THE PICTURES right, AND LOCATION — like NAME OLD TRAFFORD".
    /// Nothing else in the pipeline can name Old Trafford: geocoding is off by
    /// decision, `namedPlaces` is empty on his device, and the classifier's
    /// entire speakable vocabulary is 70 common nouns. The stadium names
    /// itself on its own ring boards, five times, at confidence 1.0.
    ///
    /// IT IS EVIDENCE, NOT COPY — the same contract `sceneDescription` carries
    /// and a stricter one. No caption may print a line from here. The reader
    /// is `RecognizedTextGate`, which admits a phrase only when several
    /// independent 1.0 reads of the same post agree on it, and every rule it
    /// applies was written against the measured failures: `Hally Potter`,
    /// `LOVIS STADIUM`, `MAKE AMBRICA` and `srom Old Traitore` are all
    /// confidence-1.0 lines off this roll.
    ///
    /// `nil` means the frame was never read, which is normal: an index written
    /// before this field existed, or a frame the provenance gate refused.
    public var recognizedText: [RecognizedTextLine]?

    /// The longest side, in pixels, of the image `recognizedText` was read
    /// from — because THE SAME PHOTOGRAPH SAYS DIFFERENT THINGS AT DIFFERENT
    /// RESOLUTIONS and until now nothing recorded which one was asked.
    ///
    /// The whole-library read that produced every OCR caption this project
    /// has reported ran at 2048 px on the original file. The device scores
    /// from a 512 px derivative. Re-reading the identical 4,978 originals at
    /// 512 px keeps 52% of the lines and 25% of them verbatim, and 306 assets
    /// go from having text to having none — so a caption measured on the Mac
    /// can be unreachable on the phone with no error anywhere. Recording the
    /// resolution makes that difference a number in the index instead of a
    /// surprise in the feed, and it is what tells a later pass which frames
    /// are still owed a proper read.
    ///
    /// `nil` means an index written before this field existed, or a frame
    /// never read at all.
    public var textReadLongestSide: Double?

    /// THE COLOUR THE WHOLE FRAME AVERAGES TO, in LINEAR light — three
    /// channels, 0...1, from a 16x16 box downsample.
    ///
    /// It exists for one consumer: the PLATE a multi-photograph page is laid
    /// on (`PlateColor.derived`), which is the chromaticity of the photographs
    /// at one fixed very dark luminance — what is left of a photograph when you
    /// take the photograph out of it. Working in LINEAR light rather than in
    /// HSV is the whole difference between rgb(16,15,13), which is black, and
    /// rgb(19,35,0), which is a football pitch, and it is why this is recorded
    /// rather than derived from anything already here: nothing else in the
    /// index knows what colour a photograph is.
    ///
    /// The same three numbers also answer whether a set of photographs is a
    /// TYPOLOGY (`TemplateFrame.chromaticity`), which decides whether a page
    /// gets a hero or gets equality.
    ///
    /// `nil` means an index written before this field existed, or a frame that
    /// was never scored from pixels. The plate then falls back to neutral,
    /// which is a mount rather than a grey slab because it is the SCRIM
    /// COMPENSATION that makes a plate flat, not the chroma.
    public var meanLinearRGB: [Double]?

    /// THE BOXES VISION ALREADY DREW, and the pipeline threw away.
    ///
    /// `GenerateAttentionBasedSaliencyImageRequest` reports salient OBJECTS —
    /// rectangles — and `CropPlanner.hint` reduced them to the CENTRE of their
    /// union and stored that as `CropHint.saliencyPoint`. A point cannot say
    /// how big a subject is, cannot be kept whole by a crop, and cannot tell a
    /// page which of its photographs has a subject at all.
    ///
    /// WHICH IS THE 20.2%. Measured on his live feed: of the frames the
    /// classifier calls people, one in five carries no face rectangle, because
    /// faces are detected on a 512 px derivative and a distant group arrives
    /// blind. Those frames were subjectless to every rule downstream — and
    /// three quarters of all placed frames have no face box at all. The
    /// saliency boxes are their first subject geometry, and they cost nothing:
    /// the request already runs, on every frame, in the same batched perform.
    ///
    /// Vision's own space, origin BOTTOM-LEFT, exactly as `faceRects` are
    /// stored. `TemplateCropHint` flips them once, where it flips the faces.
    ///
    /// `nil` means an index written before this field existed, or a frame never
    /// scored from pixels — never "no subject". A reader falls back to the
    /// saliency point and then to nothing, and NOTHING may force a device-wide
    /// rescore for this: new scans and frames rescored for their own reasons
    /// gain boxes progressively, and the feed improves under them.
    public var salientRects: [NormalizedRect]?

    /// A FIELD ADDED HERE MAY NEVER COST A USER THEIR ROLL — and this is the
    /// type where that rule is worth the most.
    ///
    /// These are the scored signals: the only thing in the index that cannot
    /// be recomputed without running Vision over the whole library again,
    /// which on his phone is hours. A single non-Optional addition to this
    /// struct would make every signal on every existing install undecodable,
    /// and `PersistedReplayState.init(from:)` would answer that by dropping
    /// the section and clearing `scoredAssetIDs` — a correct recovery, and a
    /// full reindex the reader never asked for. Reading with `decodeIfPresent`
    /// means the addition costs nothing at all: old signals decode with the
    /// new field at its default and the pipeline fills it as it rescores for
    /// its own reasons.
    ///
    /// `assetID` stays required: a signal that does not say what it is a
    /// signal ABOUT cannot be keyed, healed, or attributed, and defaulting it
    /// would put an empty-id record into the map.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        assetID = try container.decode(String.self, forKey: .assetID)
        aestheticScore = try container.decodeIfPresent(
            Double.self, forKey: .aestheticScore
        ) ?? 0
        isUtility = try container.decodeIfPresent(
            Bool.self, forKey: .isUtility
        ) ?? false
        faceRects = try container.decodeIfPresent(
            [NormalizedRect].self, forKey: .faceRects
        ) ?? []
        sceneLabels = try container.decodeIfPresent(
            [SceneLabel].self, forKey: .sceneLabels
        ) ?? []
        featureVector = try container.decodeIfPresent(
            [Double].self, forKey: .featureVector
        ) ?? []
        videoFrames = try container.decodeIfPresent(
            [VideoFrameSignal].self, forKey: .videoFrames
        ) ?? []
        textRegionCount = try container.decodeIfPresent(
            Int.self, forKey: .textRegionCount
        )
        textRegionCoverage = try container.decodeIfPresent(
            Double.self, forKey: .textRegionCoverage
        )
        sceneDescription = try container.decodeIfPresent(
            String.self, forKey: .sceneDescription
        )
        recognizedText = try container.decodeIfPresent(
            [RecognizedTextLine].self, forKey: .recognizedText
        )
        textReadLongestSide = try container.decodeIfPresent(
            Double.self, forKey: .textReadLongestSide
        )
        meanLinearRGB = try container.decodeIfPresent(
            [Double].self, forKey: .meanLinearRGB
        )
        salientRects = try container.decodeIfPresent(
            [NormalizedRect].self, forKey: .salientRects
        )
    }

    public init(
        assetID: String,
        aestheticScore: Double,
        isUtility: Bool = false,
        faceRects: [NormalizedRect] = [],
        sceneLabels: [SceneLabel] = [],
        featureVector: [Double] = [],
        videoFrames: [VideoFrameSignal] = [],
        textRegionCount: Int? = nil,
        textRegionCoverage: Double? = nil,
        sceneDescription: String? = nil,
        recognizedText: [RecognizedTextLine]? = nil,
        textReadLongestSide: Double? = nil,
        meanLinearRGB: [Double]? = nil,
        salientRects: [NormalizedRect]? = nil
    ) {
        self.assetID = assetID
        self.aestheticScore = min(1, max(0, aestheticScore))
        self.isUtility = isUtility
        self.faceRects = faceRects
        self.sceneLabels = Array(sceneLabels.sorted { $0.confidence > $1.confidence }.prefix(10))
        self.featureVector = featureVector
        self.videoFrames = videoFrames
        self.textRegionCount = textRegionCount.map { max(0, $0) }
        self.textRegionCoverage = textRegionCoverage.map {
            min(1, max(0, $0))
        }
        self.sceneDescription = sceneDescription
        self.recognizedText = recognizedText
        self.textReadLongestSide = textReadLongestSide.map { max(0, $0) }
        self.meanLinearRGB = meanLinearRGB.flatMap {
            $0.count == 3 && $0.allSatisfy(\.isFinite)
                ? $0.map { min(1, max(0, $0)) } : nil
        }
        // A non-finite rectangle is a bad measurement, not a subject, and the
        // crop solver's whole contract is that it never invents geometry. They
        // are dropped here, once, rather than in each reader. An EMPTY list
        // after filtering still means "asked, nothing salient" — which is a
        // different fact from `nil`, "never asked" — so it is kept.
        self.salientRects = salientRects.map {
            $0.filter {
                $0.x.isFinite && $0.y.isFinite
                    && $0.width.isFinite && $0.height.isFinite
                    && $0.width > 0 && $0.height > 0
            }
        }
    }

    /// Whether this frame is known to carry text — the one predicate that
    /// decides which frames are owed the 2048 px re-read.
    ///
    /// IT IS A UNION, AND THE SECOND HALF IS NOT REDUNDANT. It reads as
    /// belt-and-braces — surely anything the recognizer read, the rectangle
    /// detector saw first — and a proposal to drop the seventh Vision request
    /// on frames where `textRegionCount == 0` rests on exactly that
    /// assumption. On the owner's own device index the assumption is false:
    /// of 2,771 scored signals, 760 have `textRegionCount == 0` AND a
    /// non-empty reading, 629 of them read at the identical 512 px the
    /// rectangle detector ran at. Re-measured on a later index of the same
    /// roll (3,266 signals): 903. `DetectTextRectangles` is precise (87% of
    /// its positives read out) and only about half sensitive (it finds 755 of
    /// the 1,515 frames that turn out to have words), because it is a
    /// dense-block detector and half this roll's text is a sign, a shirt, a
    /// receipt line or a UI label.
    ///
    /// So the recognizer's own output is the ONLY thing that admits those
    /// frames here, and this predicate is the only gate to the high-resolution
    /// read. Gate the recognizer on the detector and 27% of the roll loses its
    /// reading permanently — it can never become evidence, because nothing
    /// would ever ask it again.
    public var hasTextEvidence: Bool {
        (textRegionCount ?? 0) > 0 || !(recognizedText ?? []).isEmpty
    }

    public var faceCount: Int { faceRects.count }

    /// The fraction of the frame a face has to fill before it counts as
    /// SOMEONE IN THE ROOM rather than a face that happens to be in the
    /// picture.
    ///
    /// Written once, here, because three places already used the same number
    /// (`EventSegmenter.isDocumentationScene`, the documentation-scene guard
    /// in `M2VisionPolicy`) and a fourth was about to. The bar is an AREA and
    /// not a count on purpose: a photographed squad list or a passport spread
    /// is a dozen card portraits, each under one percent of the frame, and a
    /// count-based guard hands both of them an exemption.
    public static let bigFaceMinimumArea = 0.018

    /// True when at least one face fills `bigFaceMinimumArea` of the frame.
    ///
    /// This is the one CONTENT signal the junk doctrine tolerates as a
    /// provenance-grade fact: no screenshot of a spreadsheet has a face
    /// filling two percent of it, and no crop of a receipt does either.
    public var hasBigFace: Bool {
        faceRects.contains { $0.width * $0.height >= Self.bigFaceMinimumArea }
    }
}

// MARK: - Intermediate pipeline state

public struct Session: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var assetIDs: [String]
    public var startDate: Date
    public var endDate: Date
    public var representativeCoordinate: Coordinate?
    public var localTimeZoneIdentifier: String?

    public init(
        id: String,
        assetIDs: [String],
        startDate: Date,
        endDate: Date,
        representativeCoordinate: Coordinate?,
        localTimeZoneIdentifier: String?
    ) {
        self.id = id
        self.assetIDs = assetIDs
        self.startDate = startDate
        self.endDate = endDate
        self.representativeCoordinate = representativeCoordinate
        self.localTimeZoneIdentifier = localTimeZoneIdentifier
    }
}

/// The v4 pipeline atom: one contiguous stretch of real shooting — bounded by
/// the user's own capture rhythm, place changes, and visual discontinuity —
/// computed once, before any lens. Lenses aggregate whole events, so a post
/// can never mix media from unrelated occasions: the incoherence class that
/// bucket lenses kept producing is structurally unrepresentable.
public struct CaptureEvent: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// Chronological, deterministic order.
    public var assetIDs: [String]
    public var startDate: Date
    public var endDate: Date
    public var representativeCoordinate: Coordinate?
    public var localTimeZoneIdentifier: String?
    /// Local calendar day of the event's start ("YYYY-MM-DD").
    public var localDayKey: String
    /// Share of Vision-scored members with at least one face.
    public var faceDensity: Double
    /// Mean aesthetic score across scored members (0 when unscored).
    public var meanAesthetic: Double
    /// The event-level "does this deserve a post" score (worthiness formula).
    public var worthiness: Double
    public var photoCount: Int
    public var videoCount: Int
    /// Confidence-ordered dominant scene labels across members.
    public var topLabels: [SceneLabel]

    public init(
        id: String,
        assetIDs: [String],
        startDate: Date,
        endDate: Date,
        representativeCoordinate: Coordinate? = nil,
        localTimeZoneIdentifier: String? = nil,
        localDayKey: String,
        faceDensity: Double = 0,
        meanAesthetic: Double = 0,
        worthiness: Double = 0,
        photoCount: Int = 0,
        videoCount: Int = 0,
        topLabels: [SceneLabel] = []
    ) {
        self.id = id
        self.assetIDs = assetIDs
        self.startDate = startDate
        self.endDate = endDate
        self.representativeCoordinate = representativeCoordinate
        self.localTimeZoneIdentifier = localTimeZoneIdentifier
        self.localDayKey = localDayKey
        self.faceDensity = ReplayMath.clamp01(faceDensity)
        self.meanAesthetic = ReplayMath.clamp01(meanAesthetic)
        self.worthiness = ReplayMath.clamp01(worthiness)
        self.photoCount = max(0, photoCount)
        self.videoCount = max(0, videoCount)
        self.topLabels = topLabels
    }

    public var assetCount: Int { assetIDs.count }
}

public enum LensType: String, Codable, CaseIterable, Sendable {
    case trip
    case outing
    case day
    case placeAffinity
    case anniversary
    case season
    case hero
    case burstStory
    case peopleV2
}

public enum Season: String, Codable, CaseIterable, Sendable {
    case winter
    case spring
    case summer
    case autumn
}

public struct ClusterFeatures: Codable, Hashable, Sendable {
    public var span: TimeInterval
    public var pace: Double
    public var localHourHistogram: [Int]
    public var season: Season
    public var seasonYear: Int
    public var peopleDensity: Double
    public var videoShare: Double
    public var placeKey: String?

    public init(
        span: TimeInterval = 0,
        pace: Double = 0,
        localHourHistogram: [Int] = Array(repeating: 0, count: 24),
        season: Season = .winter,
        seasonYear: Int = 1970,
        peopleDensity: Double = 0,
        videoShare: Double = 0,
        placeKey: String? = nil
    ) {
        self.span = span
        self.pace = pace
        self.localHourHistogram = localHourHistogram
        self.season = season
        self.seasonYear = seasonYear
        self.peopleDensity = peopleDensity
        self.videoShare = videoShare
        self.placeKey = placeKey
    }
}

public struct AggregateTheme: Codable, Hashable, Sendable {
    public var labelWeights: [String: Double]
    public var featureCentroid: [Double]

    public init(labelWeights: [String: Double] = [:], featureCentroid: [Double] = []) {
        self.labelWeights = labelWeights
        self.featureCentroid = featureCentroid
    }
}

public struct AssetCohesion: Codable, Hashable, Sendable {
    public var assetID: String
    public var featureDistance: Double
    public var labelOverlap: Double
    public var fit: Double
    public var isDemoted: Bool

    public init(
        assetID: String,
        featureDistance: Double,
        labelOverlap: Double,
        fit: Double,
        isDemoted: Bool
    ) {
        self.assetID = assetID
        self.featureDistance = featureDistance
        self.labelOverlap = labelOverlap
        self.fit = fit
        self.isDemoted = isDemoted
    }
}

public struct ClusterCandidate: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var assetIDs: [String]
    public var lens: LensType
    public var confidence: Double
    public var features: ClusterFeatures
    public var theme: AggregateTheme?
    public var assetCohesion: [AssetCohesion]
    public var cohesionScore: Double?
    public var sourceSessionIDs: [String]
    /// Whole capture events this cluster aggregates, in chronological order.
    /// Optional so pre-v4 checkpoints stay decodable; bucket-lens clusters
    /// leave it nil.
    public var eventIDs: [String]?
    /// Whether this cluster CLAIMS to be about an occasion at all.
    ///
    /// `eventIDs == nil` used to mean two different things and post assembly
    /// could not tell them apart: "unknown — work it out from the frames"
    /// (a bucket-lens cluster) and "deliberately NONE" (a month bag, a
    /// subject catalogue, a quarter of residue — a bag of unrelated moments
    /// that is not the telling of any occasion). Six builders in
    /// `M2PostGeneration` set `eventIDs = nil` meaning the second, and
    /// `makeCandidate` re-derived provenance over the top of them, which made
    /// an aggregate a HUB in the budget wall's union-find and spent one
    /// catalogue's spacing budget as if it were twenty real occasions.
    ///
    /// `nil` is "unknown", which is what every existing caller means, so the
    /// distinction is additive. Optional and not `Bool` on purpose:
    /// synthesised `Codable` does not default missing keys, and a
    /// non-Optional field on a persisted value silently fails to decode
    /// everything written before it existed.
    public var claimsOccasion: Bool?

    public init(
        id: String,
        assetIDs: [String],
        lens: LensType,
        confidence: Double,
        features: ClusterFeatures,
        theme: AggregateTheme? = nil,
        assetCohesion: [AssetCohesion] = [],
        cohesionScore: Double? = nil,
        sourceSessionIDs: [String] = [],
        eventIDs: [String]? = nil,
        claimsOccasion: Bool? = nil
    ) {
        self.id = id
        self.assetIDs = assetIDs
        self.lens = lens
        self.confidence = min(1, max(0, confidence))
        self.features = features
        self.theme = theme
        self.assetCohesion = assetCohesion
        self.cohesionScore = cohesionScore
        self.sourceSessionIDs = sourceSessionIDs
        self.eventIDs = eventIDs
        self.claimsOccasion = claimsOccasion
    }
}

public enum AssetDisposition: Codable, Hashable, Sendable {
    case pendingVision
    case available
    case junk(reason: JunkReason)
    case deduped(keptSiblingID: String)
    case cohesionDemoted(clusterID: String, featureDistance: Double, labelOverlap: Double)
    case excluded(rule: String)
}

public enum JunkReason: String, Codable, CaseIterable, Sendable {
    case screenshot
    case savedImage
    case tooSmall
    case corruptVideo
    case utilityVision
    case semanticUtility
    case aestheticFloor
    /// Condemned by the learned probe over the image embedding rather than by
    /// any hand-written rule.
    case learnedJunk
}

public struct AssetDecision: Codable, Hashable, Sendable {
    public var assetID: String
    public var disposition: AssetDisposition

    public init(assetID: String, disposition: AssetDisposition) {
        self.assetID = assetID
        self.disposition = disposition
    }
}

// MARK: - Posts

public enum PostArchetype: String, Codable, CaseIterable, Sendable {
    case tripRecap
    case montage
    case photoDump
    case heroShot
    case thenAndNow
    case seasonRecap
}

/// The shape a post is drawn in — the feed's whole visual vocabulary.
///
/// This lives in Core rather than in the view layer because two stages need
/// the same answer: the feed draws it, and the ranker spreads it across an
/// occasion's tellings so the same night is never built the same way twice.
/// Two definitions would let the ranker congratulate itself for varying
/// something the screen renders identically — which is exactly the state this
/// type was added to end. Before it, `PostTemplates.swift` branched the feed
/// on `orderedAssetIDs.count > 1` and on nothing else, so `montage`,
/// `photoDump`, `tripRecap` and `seasonRecap` all drew the identical carousel
/// and `archetype` — the field every ranking wall arbitrates over — reached
/// the reader only as the number of dots in the segment bar.
public enum PostLayout: String, Codable, CaseIterable, Sendable {
    /// One frame, full bleed. The held look.
    case single
    /// Tiles, two to a row. The contact sheet.
    case mosaic
    /// One frame per page. The walk-through.
    case carousel

    /// Tiles a mosaic page aims for. Not a hard size — `pages` balances the
    /// post across whole pages so a twelve-frame dump is 4+4+4 and a
    /// ten-frame dump is 4+3+3 rather than 4+4+2 with half a page of black.
    public static let mosaicTileTarget = 4
    /// Fewest frames worth tiling. Three is a real page — two half-width
    /// tiles over one that spans the row — and rendering the reference roll
    /// both ways, three doubles the tiled share of the feed from 6% to 11%
    /// and is what turns the audited concert from seven carousels and one
    /// mosaic into six and two. Two is not a page: a pair of half-width
    /// full-height strips letterboxes portrait photographs badly, and a
    /// camera roll is mostly portrait.
    public static let mosaicMinimumFrames = 3

    /// Whether a frame set's DIMENSIONS agree well enough to tile.
    ///
    /// The owner's verdict on mosaics, verbatim: "it just looks off sometimes
    /// when the DIMENSIONS of the pictures is bad." A mosaic tile is a
    /// portrait box — half the width of a portrait page — so the only frame
    /// that fills one is a portrait frame. A landscape or square photograph
    /// aspect-fits into a tile the same way it would into `split`'s
    /// half-height rows, the shape that was killed for exactly that render:
    /// a small picture floating in blurred bands. So the rule is one
    /// orientation class, and the class the tile itself belongs to:
    /// **every frame portrait** (`pixelHeight > pixelWidth`), no judgement
    /// call, no aspect arithmetic.
    ///
    /// Measured on the reference feed (`fable-0805/mosaic/mosaic-survival.json`):
    /// 16 of 53 drawn mosaics carried a landscape or panoramic frame, among
    /// them the post the eye verdict called "Emerald Bay crushed into a tile".
    /// Candidate bands (strict portrait, w/h <= 0.9, w/h <= 1.05) all keep the
    /// same 36 — the roll is 75% portrait and mixes are not marginal — so the
    /// crispest statement wins. All-landscape sets fail too: the tile stays
    /// portrait no matter what is put in it.
    public static func framesTile(dimensions: [(width: Int, height: Int)]) -> Bool {
        !dimensions.isEmpty && dimensions.allSatisfy { $0.height > $0.width }
    }

    public static func of(archetype: PostArchetype, frameCount: Int) -> PostLayout {
        if archetype == .heroShot || frameCount <= 1 { return .single }
        // A dump is a handful of frames of one loose thing, and carries no
        // video by construction (`M2PostGeneration` refuses a video-heavy
        // photoDump). That is exactly what tiles well, and exactly what reads
        // worst as a slow one-at-a-time walk.
        //
        // Below the tiling floor it stays a carousel. The first version of
        // this enum had a fourth shape, `split` — exactly two frames stacked
        // at half height — and rendering the reference feed and looking at it
        // killed it: a camera roll is mostly PORTRAIT, so a half-height row
        // letterboxes a phone photograph into a landscape box with blurred
        // bands above and below, smaller and worse than the same photograph
        // full bleed. Mosaic tiles keep the page's own portrait proportions,
        // which is why they work where split did not. A shape that makes the
        // photographs worse is not variety.
        // See Tools/loop/work/arch-0805/sheets for both renders.
        //
        // NOTE: this is the shape of the ARCHETYPE, blind to video and to
        // frame dimensions. Anything that can see the frames must go through
        // `available`/`resolve`, which take both and are the only paths the
        // ranker and the feed read.
        if archetype == .photoDump, frameCount >= mosaicMinimumFrames { return .mosaic }
        return .carousel
    }

    /// Every shape this frame set may honestly wear, natural shape first.
    ///
    /// `of` answers "what shape IS this post", which is a derivation from the
    /// archetype label and nothing else — so a stills-only twelve-frame
    /// `montage` had exactly one shape available to it and a video-heavy
    /// occasion had exactly one available to every one of its tellings. That is
    /// the supply side of the repetition the owner reported: the ranker gained
    /// a mechanism to vary form and had almost nothing to vary it with.
    ///
    /// This answers the different question — what COULD it wear — and it is the
    /// menu both stages read. `first` is always `of(...)`, so nothing changes
    /// shape unless something deliberately asks for the alternative.
    ///
    /// The membership is decided by what survives the render, not by taste:
    ///
    /// * **Tiles need three frames.** Below three there is no page: a two-tile
    ///   row letterboxes portrait photographs into landscape boxes, which is
    ///   what killed the `split` shape on a roll that is mostly portrait.
    /// * **Tiles never hold clips.** The owner, verbatim: "the split screen
    ///   stuff DOESN'T WORK WITH VIDEO." A tile shows a clip's poster and does
    ///   not play it — `PostTemplates` passes `allowVideo: false`, and it
    ///   must: `PlaybackController` keeps exactly two `AVPlayer`s and plays
    ///   exactly one, so four playing tiles is a different playback
    ///   architecture, not a layout. Under `maximumAssetUsesPerFeed = 1` a
    ///   tiled clip is therefore a clip that never moves ANYWHERE in the
    ///   feed. The previous menu allowed that as "the alternative, once per
    ///   occasion" and the reference feed showed the price: six shipped
    ///   mosaics holding frozen clips, one of them a concert post with eight.
    ///   Video excludes mosaic from the menu entirely; a post with motion in
    ///   it is a post whose motion plays.
    /// * **Tiles need dimensions that agree.** `framesTile(dimensions:)` —
    ///   every frame portrait, because the tile is. His verdict on the
    ///   renders that mixed in a landscape frame: "it just looks off ... when
    ///   the DIMENSIONS of the pictures is bad." Rather a swipeable post than
    ///   a letterboxed tile, so everything that fails the rule is a carousel.
    /// * **`thenAndNow` is a carousel and only a carousel.** Its THEN and NOW
    ///   capsules are drawn on page 0 and page 1; putting both frames on one
    ///   page erases the comparison that is the entire post.
    /// * **One frame is one frame.** No arrangement of a single photograph is
    ///   a different shape. This is where the vocabulary genuinely runs out:
    ///   an occasion told only through heroes has one shape available to every
    ///   telling and no re-drawing can help it.
    public static func available(
        archetype: PostArchetype,
        frameCount: Int,
        videoCount: Int,
        framesTile: Bool
    ) -> [PostLayout] {
        if archetype == .heroShot || frameCount <= 1 { return [.single] }
        if archetype == .thenAndNow { return [.carousel] }
        guard frameCount >= mosaicMinimumFrames,
              videoCount == 0,
              framesTile
        else { return [.carousel] }
        // A dump carries no video by construction and tiles by nature; a story
        // that holds motion tiles only when asked.
        if archetype == .photoDump { return [.mosaic, .carousel] }
        return [.carousel, .mosaic]
    }

    /// Frames on one page, nominal — for indexing into the post's frame list.
    public var framesPerPage: Int {
        switch self {
        case .single, .carousel: return 1
        case .mosaic: return PostLayout.mosaicTileTarget
        }
    }

    /// The frames grouped into the pages a reader swipes. Every frame appears
    /// on exactly one page: a layout may re-group a post, never hide part of it.
    public func pages<T>(_ frames: [T]) -> [[T]] {
        switch self {
        case .single: return frames.isEmpty ? [] : [[frames[0]]]
        case .carousel: return frames.map { [$0] }
        case .mosaic:
            guard !frames.isEmpty else { return [] }
            let count = max(1, Int(
                (Double(frames.count) / Double(PostLayout.mosaicTileTarget)).rounded()
            ))
            var out: [[T]] = []
            var start = 0
            for page in 0..<count {
                let remaining = frames.count - start
                let size = remaining / (count - page)
                    + (remaining % (count - page) > 0 ? 1 : 0)
                out.append(Array(frames[start..<(start + size)]))
                start += size
            }
            return out
        }
    }
}

public enum FrameKind: String, Codable, CaseIterable, Sendable {
    case fullBleed9x16
    case card4x5
    case gridCell
}

public struct CropHint: Codable, Hashable, Sendable {
    public var frame: FrameKind
    public var preferredRect: NormalizedRect?
    public var faceRects: [NormalizedRect]
    public var saliencyPointX: Double?
    public var saliencyPointY: Double?

    /// Missing keys default rather than throw, for the reason written at
    /// `VisionSignals.init(from:)`: a crop hint is earned during scoring, so
    /// losing the section costs the same reindex the signals do. `frame` is
    /// the one required field — a hint that does not say which frame it was
    /// computed for would be applied to the wrong one.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        frame = try container.decode(FrameKind.self, forKey: .frame)
        preferredRect = try container.decodeIfPresent(
            NormalizedRect.self, forKey: .preferredRect
        )
        faceRects = try container.decodeIfPresent(
            [NormalizedRect].self, forKey: .faceRects
        ) ?? []
        saliencyPointX = try container.decodeIfPresent(
            Double.self, forKey: .saliencyPointX
        )
        saliencyPointY = try container.decodeIfPresent(
            Double.self, forKey: .saliencyPointY
        )
    }

    public init(
        frame: FrameKind,
        preferredRect: NormalizedRect? = nil,
        faceRects: [NormalizedRect] = [],
        saliencyPointX: Double? = nil,
        saliencyPointY: Double? = nil
    ) {
        self.frame = frame
        self.preferredRect = preferredRect
        self.faceRects = faceRects
        self.saliencyPointX = saliencyPointX
        self.saliencyPointY = saliencyPointY
    }
}

public struct VideoTrim: Codable, Hashable, Sendable {
    public var assetID: String
    public var start: TimeInterval
    public var duration: TimeInterval

    public init(assetID: String, start: TimeInterval, duration: TimeInterval) {
        self.assetID = assetID
        self.start = start
        self.duration = duration
    }
}

public struct CaptionInputs: Codable, Hashable, Sendable {
    public var startDate: Date
    public var endDate: Date
    public var season: Season
    /// Capture-local timezones for the chronological endpoints. They remain
    /// optional because capture metadata can be absent or malformed.
    public var startTimeZoneIdentifier: String?
    public var endTimeZoneIdentifier: String?
    /// Explicit fallback captured from the device when the recipe is made.
    /// Older payloads omit this and resolve against `TimeZone.current`.
    public var deviceTimeZoneIdentifier: String?
    /// Backward-compatible view of the former single-zone contract. Assigning
    /// it intentionally applies the same zone to both endpoints.
    public var timeZoneIdentifier: String? {
        get { startTimeZoneIdentifier }
        set {
            startTimeZoneIdentifier = newValue
            endTimeZoneIdentifier = newValue
        }
    }
    public var placeName: String?
    /// True when `placeName` was READ OFF THE PIXELS rather than set by the
    /// owner.
    ///
    /// It exists because the two have different standing in a sentence. A
    /// user-named place is a label on a map pin and belongs where the writer
    /// has always put it — near the bottom of `occasionCopy`, under the
    /// subject and the venue. A place the photograph prints about itself is
    /// the single most specific thing the post knows, and the whole caption
    /// brief is that it should lead: "went to the arena" over Old Trafford is
    /// the failure, and the ring boards say the name six times.
    ///
    /// Nothing else changes shape: `namedPlaces` is empty on the measured
    /// device, so a place has never in fact reached the low branch at all.
    public var placeWasRead: Bool
    /// The owner's own name is printed in one of this post's frames.
    ///
    /// A boolean and never a string, deliberately. The evidence is a fuzzy
    /// match against a name the app already knows, so the OCR here is answering
    /// a yes/no question rather than supplying words — which is what makes it
    /// safe to trust a 0.5 read on the one post where it matters, the ceremony
    /// certificate that shipped captioned "one from march 2".
    public var ownerNameInFrame: Bool
    /// The venue this occasion happened at, when a Vision label names one.
    ///
    /// Separate from `labels` because it is held to a different evidence
    /// standard. A subject word has to appear in a share of the post's frames
    /// before copy may say it; a venue word does not, because being at the zoo
    /// is a property of the day rather than of a frame. Separate from
    /// `placeName` because that is a gazetteer proper noun ("Marseille") and
    /// this is a common noun that needs an article.
    public var venueName: String?
    public var labels: [String]
    public var assetCount: Int
    public var anniversaryYears: Int?
    /// Facts a caption can actually be about. Month, season and a generic
    /// scene label ("people, adult, outdoor") are what produced "summer 2023":
    /// there was nothing specific enough in the inputs to say anything else.
    /// The most faces in any one frame, how many clips there are and how long
    /// the longest runs, whether it happened after dark, which weekday, and
    /// whether the date lands on a holiday — these are what let copy be about
    /// the occasion rather than about the calendar.
    public var peopleCount: Int
    public var videoCount: Int
    public var longestVideoSeconds: Double
    public var isAfterDark: Bool
    /// True only when the post is a night post AND some frame's local hour is
    /// 00-04. "well past midnight energy" over a 21:21 photo is a lie the
    /// clock can prove; the phrase is only available when a frame actually
    /// crossed midnight.
    public var hasFramePastMidnight: Bool
    /// One `year * 100 + month` per member, in the member's caption-resolved
    /// local zone. The endpoints alone let "eleven frames from January" ship
    /// over a January-to-June collection: the anchor was January, so the
    /// claim validated. A month or year a caption names is checked against
    /// every member, not the anchor. Empty on legacy payloads, in which case
    /// validation falls back to the endpoint span.
    public var memberLocalYearMonths: [Int]
    public var weekday: String?
    public var holiday: String?
    /// One sentence about what is actually visible in the post's hero frame,
    /// written by the on-device vision model from the pixels themselves.
    ///
    /// `labels` are Vision classifier tags ("people, adult, outdoor") and are
    /// the reason captions defaulted to the calendar: they describe a category,
    /// not a moment. This describes the moment. Optional and defaulted so every
    /// existing payload, fixture and test keeps decoding unchanged, and so the
    /// caption path stays honest when no model is resident.
    public var sceneDescription: String?
    /// What the describer wrote about the post's OTHER frames, in delivered
    /// order, lead excluded. Corroboration evidence, never copy: the writer
    /// speaks nouns from `sceneDescription` alone (the caption is read over
    /// the picture the page shows), and this answers whether the post as a
    /// whole repeats a noun the lead happens to mention. "The black handbag"
    /// shipped as an arena post's subhead off one woman at the edge of one
    /// frame, while six sibling descriptions talked about footballers on a
    /// pitch — one incidental mention against six silent witnesses.
    public var memberDescriptions: [String]

    // MARK: - Facts the pipeline already computes and used to throw away
    //
    // Everything below was measurable at the construction site before this
    // existed; none of it reached the writer. A caption cannot notice what it
    // was never told, and "there is nothing to say about this post" was mostly
    // the writer never being handed the interesting part.

    /// Seconds between the post's first and last frame.
    ///
    /// The two endpoints alone cannot tell eleven frames shot inside four
    /// minutes from eleven frames spread over eleven hours, and those are
    /// completely different posts. The value was literally computed at the
    /// construction site as a gate on the venue name and then dropped.
    public var spanSeconds: Double

    /// How many distinct days of the WHOLE roll carry the subject this post is
    /// about, and how many days the roll holds in total.
    ///
    /// The rarity term (`-log(documentCount / libraryTotal)`) was already
    /// computed while choosing which label to speak, and only the winning
    /// string survived — so copy could not tell "dog, which is a third of your
    /// roll" from "aurora, which happened twice". Days rather than frames
    /// because forty photos of one aurora is still one night.
    public var subjectDayCount: Int?
    public var libraryDayCount: Int

    /// Frames in this post the owner starred themselves. The single strongest
    /// explicit signal in the library, and it reached nothing.
    public var favouriteCount: Int

    /// The largest face in the post as a fraction of its own frame. A face
    /// filling a third of the picture is a portrait; five small ones across a
    /// wide shot are a scene. `peopleCount` alone cannot separate them.
    public var largestFaceArea: Double

    /// Faces in the frame the post OPENS on.
    ///
    /// `peopleCount` is the maximum over every member, so a post whose third
    /// tile holds six faces reads as a gathering even when the picture the
    /// reader is looking at holds none. Post #13 of SHIP2 shipped "all of us,
    /// august" over an empty Old Trafford pitch on exactly that arithmetic:
    /// faces `[0, 0, 5, 3, 6, 4]`, and the two frames with nobody in them lead.
    /// A claim about who was there is made over the photograph it is drawn on.
    public var leadFaceCount: Int

    /// The most frames this post holds inside any three-minute window — the
    /// shape of someone taking the same picture until they get it.
    public var tightestBurstCount: Int

    /// Seconds of video the feed will ACTUALLY play. `longestVideoSeconds` is
    /// the source clip; the player trims every clip to four seconds
    /// (`bestVideoTrim`), so copy built on the source length promises the
    /// reader a four-minute take they are about to not watch.
    public var playedVideoSeconds: Double

    // MARK: - Where this happened, relative to everywhere else he goes
    //
    // Half this owner's library carries a coordinate and NOT ONE of them ever
    // reached a caption: the coordinate was reduced to a grid-cell string and
    // used as a key into `namedPlaces`, which is `[:]` on every real device.
    // See `PlaceIdentity` for why the answer here is a RELATION rather than a
    // name — no gazetteer, no geocoder, no network, nothing new on disk.
    //
    // EVERY FIELD IS OPTIONAL OR HAS A "WE DO NOT KNOW" DEFAULT, and that is
    // load-bearing rather than tidy: the persisted index carries no version
    // field, so a non-optional addition bricks every install. `nil`/`false`
    // means "no claim", and an old payload captions exactly as it does today.

    /// Distinct days of the WHOLE roll spent at this post's place.
    public var placeVisitDays: Int?

    /// Distinct VISITS to it — runs of days close enough together to be one
    /// going. Visits and not days are what "how many times have I been here"
    /// means: a five-day trip is one visit, and counting its days would have
    /// its last morning captioned "the fifth time here".
    public var placeVisitCount: Int?

    /// Which visit this post sits in, 1-based. `nil` when the post's anchor
    /// day is not one the place holds.
    public var placeVisitOrdinal: Int?

    /// This post happened at the place he is at most.
    ///
    /// It exists to make the writer REFUSE. Home is 59% of this owner's
    /// geotagged days and 40 posts of his shipped feed; forty headlines
    /// reading "home again" would be the monotony he complained about,
    /// rebuilt somewhere new. The single exception worth a sentence is
    /// `placeHomecomingAfterDays`.
    public var placeIsHome: Bool

    /// How far this post's place sits from home. Carried as a fact; no line
    /// in the writer is gated on a threshold in kilometres, because a bar in
    /// km is a bar measured from HIS house and would not generalise.
    public var kilometresFromHome: Double?

    /// FAR, by this roll's own standard: the distance above sits past the
    /// 75th percentile of everywhere this roll ever goes (floored at 100 km
    /// so a two-neighbourhood roll never calls the far side of town a
    /// journey). Computed by `PlaceIdentity`, which is the only thing that
    /// can see everywhere else — the per-post writer must never invent it.
    public var placeIsFar: Bool

    /// This post is the first time he was ever here.
    public var placeFirstVisit: Bool

    /// He came back to this place at least once.
    public var placeEverReturned: Bool

    /// Away days immediately before this home day, when this home day ends a
    /// trip. `nil` on every other post — including almost every home post,
    /// which is the point.
    public var placeHomecomingAfterDays: Int?

    public init(
        startDate: Date,
        endDate: Date,
        season: Season,
        timeZoneIdentifier: String? = nil,
        startTimeZoneIdentifier: String? = nil,
        endTimeZoneIdentifier: String? = nil,
        deviceTimeZoneIdentifier: String? = nil,
        placeName: String? = nil,
        placeWasRead: Bool = false,
        ownerNameInFrame: Bool = false,
        venueName: String? = nil,
        labels: [String] = [],
        assetCount: Int,
        anniversaryYears: Int? = nil,
        peopleCount: Int = 0,
        videoCount: Int = 0,
        longestVideoSeconds: Double = 0,
        isAfterDark: Bool = false,
        weekday: String? = nil,
        holiday: String? = nil,
        sceneDescription: String? = nil,
        memberDescriptions: [String] = [],
        hasFramePastMidnight: Bool = false,
        memberLocalYearMonths: [Int] = [],
        spanSeconds: Double = 0,
        subjectDayCount: Int? = nil,
        libraryDayCount: Int = 0,
        favouriteCount: Int = 0,
        largestFaceArea: Double = 0,
        leadFaceCount: Int = 0,
        tightestBurstCount: Int = 0,
        playedVideoSeconds: Double = 0,
        placeVisitDays: Int? = nil,
        placeVisitCount: Int? = nil,
        placeVisitOrdinal: Int? = nil,
        placeIsHome: Bool = false,
        kilometresFromHome: Double? = nil,
        placeIsFar: Bool = false,
        placeFirstVisit: Bool = false,
        placeEverReturned: Bool = false,
        placeHomecomingAfterDays: Int? = nil
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.season = season
        self.startTimeZoneIdentifier = startTimeZoneIdentifier ?? timeZoneIdentifier
        self.endTimeZoneIdentifier = endTimeZoneIdentifier ?? timeZoneIdentifier
        self.deviceTimeZoneIdentifier = deviceTimeZoneIdentifier
        self.placeName = placeName
        self.placeWasRead = placeWasRead
        self.ownerNameInFrame = ownerNameInFrame
        self.venueName = venueName
        self.peopleCount = peopleCount
        self.videoCount = videoCount
        self.longestVideoSeconds = longestVideoSeconds
        self.isAfterDark = isAfterDark
        self.hasFramePastMidnight = hasFramePastMidnight
        self.memberLocalYearMonths = memberLocalYearMonths
        self.weekday = weekday
        self.holiday = holiday
        self.sceneDescription = sceneDescription
        self.memberDescriptions = memberDescriptions
        self.labels = labels
        self.assetCount = assetCount
        self.anniversaryYears = anniversaryYears
        self.spanSeconds = spanSeconds
        self.subjectDayCount = subjectDayCount
        self.libraryDayCount = libraryDayCount
        self.favouriteCount = favouriteCount
        self.largestFaceArea = largestFaceArea
        self.leadFaceCount = leadFaceCount
        self.tightestBurstCount = tightestBurstCount
        self.playedVideoSeconds = playedVideoSeconds
        self.placeVisitDays = placeVisitDays
        self.placeVisitCount = placeVisitCount
        self.placeVisitOrdinal = placeVisitOrdinal
        self.placeIsHome = placeIsHome
        self.kilometresFromHome = kilometresFromHome
        self.placeIsFar = placeIsFar
        self.placeFirstVisit = placeFirstVisit
        self.placeEverReturned = placeEverReturned
        self.placeHomecomingAfterDays = placeHomecomingAfterDays
    }

    private enum CodingKeys: String, CodingKey {
        case startDate
        case endDate
        case season
        case timeZoneIdentifier
        case startTimeZoneIdentifier
        case endTimeZoneIdentifier
        case deviceTimeZoneIdentifier
        case placeName
        case placeWasRead
        case ownerNameInFrame
        case venueName
        case labels
        case assetCount
        case anniversaryYears
        case peopleCount
        case videoCount
        case longestVideoSeconds
        case isAfterDark
        case hasFramePastMidnight
        case memberLocalYearMonths
        case weekday
        case holiday
        case sceneDescription
        case memberDescriptions
        case spanSeconds
        case subjectDayCount
        case libraryDayCount
        case favouriteCount
        case largestFaceArea
        case leadFaceCount
        case tightestBurstCount
        case playedVideoSeconds
        case placeVisitDays
        case placeVisitCount
        case placeVisitOrdinal
        case placeIsHome
        case kilometresFromHome
        case placeIsFar
        case placeFirstVisit
        case placeEverReturned
        case placeHomecomingAfterDays
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startDate = try container.decode(Date.self, forKey: .startDate)
        endDate = try container.decode(Date.self, forKey: .endDate)
        season = try container.decode(Season.self, forKey: .season)
        let legacyTimeZoneIdentifier = try container.decodeIfPresent(
            String.self,
            forKey: .timeZoneIdentifier
        )
        startTimeZoneIdentifier = try container.decodeIfPresent(
            String.self,
            forKey: .startTimeZoneIdentifier
        ) ?? legacyTimeZoneIdentifier
        endTimeZoneIdentifier = try container.decodeIfPresent(
            String.self,
            forKey: .endTimeZoneIdentifier
        ) ?? legacyTimeZoneIdentifier
        deviceTimeZoneIdentifier = try container.decodeIfPresent(
            String.self,
            forKey: .deviceTimeZoneIdentifier
        )
        placeName = try container.decodeIfPresent(String.self, forKey: .placeName)
        // Absent in every payload written before a place could be read off a
        // sign; false means "the owner named it", which is what every older
        // recipe meant.
        placeWasRead = try container.decodeIfPresent(
            Bool.self, forKey: .placeWasRead
        ) ?? false
        ownerNameInFrame = try container.decodeIfPresent(
            Bool.self, forKey: .ownerNameInFrame
        ) ?? false
        venueName = try container.decodeIfPresent(String.self, forKey: .venueName)
        labels = try container.decode([String].self, forKey: .labels)
        assetCount = try container.decode(Int.self, forKey: .assetCount)
        anniversaryYears = try container.decodeIfPresent(
            Int.self,
            forKey: .anniversaryYears
        )
        // Absent in payloads written before captions had anything specific to
        // say; defaults keep old recipes decodable.
        peopleCount = try container.decodeIfPresent(Int.self, forKey: .peopleCount) ?? 0
        videoCount = try container.decodeIfPresent(Int.self, forKey: .videoCount) ?? 0
        longestVideoSeconds = try container.decodeIfPresent(
            Double.self, forKey: .longestVideoSeconds
        ) ?? 0
        isAfterDark = try container.decodeIfPresent(Bool.self, forKey: .isAfterDark) ?? false
        hasFramePastMidnight = try container.decodeIfPresent(
            Bool.self, forKey: .hasFramePastMidnight
        ) ?? false
        memberLocalYearMonths = try container.decodeIfPresent(
            [Int].self, forKey: .memberLocalYearMonths
        ) ?? []
        weekday = try container.decodeIfPresent(String.self, forKey: .weekday)
        holiday = try container.decodeIfPresent(String.self, forKey: .holiday)
        sceneDescription = try container.decodeIfPresent(
            String.self,
            forKey: .sceneDescription
        )
        memberDescriptions = try container.decodeIfPresent(
            [String].self,
            forKey: .memberDescriptions
        ) ?? []
        // Absent in every payload written before the writer was told about
        // span, rarity, favourites, face size and burst shape. The defaults
        // are the "we do not know" value for each, and each observation
        // built on them requires positive evidence, so an old recipe simply
        // captions the way it always did.
        spanSeconds = try container.decodeIfPresent(
            Double.self, forKey: .spanSeconds
        ) ?? 0
        subjectDayCount = try container.decodeIfPresent(
            Int.self, forKey: .subjectDayCount
        )
        libraryDayCount = try container.decodeIfPresent(
            Int.self, forKey: .libraryDayCount
        ) ?? 0
        favouriteCount = try container.decodeIfPresent(
            Int.self, forKey: .favouriteCount
        ) ?? 0
        largestFaceArea = try container.decodeIfPresent(
            Double.self, forKey: .largestFaceArea
        ) ?? 0
        leadFaceCount = try container.decodeIfPresent(
            Int.self, forKey: .leadFaceCount
        ) ?? 0
        tightestBurstCount = try container.decodeIfPresent(
            Int.self, forKey: .tightestBurstCount
        ) ?? 0
        playedVideoSeconds = try container.decodeIfPresent(
            Double.self, forKey: .playedVideoSeconds
        ) ?? 0
        // Absent in every payload written before the writer was told WHERE a
        // post happened. `nil`/`false` is the "we make no claim" value for
        // each, and every place branch requires positive evidence, so an old
        // recipe captions exactly the way it always did. The persisted index
        // has no version field, which is why not one of these may be
        // non-optional without a default.
        placeVisitDays = try container.decodeIfPresent(
            Int.self, forKey: .placeVisitDays
        )
        placeVisitCount = try container.decodeIfPresent(
            Int.self, forKey: .placeVisitCount
        )
        placeVisitOrdinal = try container.decodeIfPresent(
            Int.self, forKey: .placeVisitOrdinal
        )
        placeIsHome = try container.decodeIfPresent(
            Bool.self, forKey: .placeIsHome
        ) ?? false
        kilometresFromHome = try container.decodeIfPresent(
            Double.self, forKey: .kilometresFromHome
        )
        placeIsFar = try container.decodeIfPresent(
            Bool.self, forKey: .placeIsFar
        ) ?? false
        placeFirstVisit = try container.decodeIfPresent(
            Bool.self, forKey: .placeFirstVisit
        ) ?? false
        placeEverReturned = try container.decodeIfPresent(
            Bool.self, forKey: .placeEverReturned
        ) ?? false
        placeHomecomingAfterDays = try container.decodeIfPresent(
            Int.self, forKey: .placeHomecomingAfterDays
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(startDate, forKey: .startDate)
        try container.encode(endDate, forKey: .endDate)
        try container.encode(season, forKey: .season)
        try container.encodeIfPresent(
            startTimeZoneIdentifier,
            forKey: .timeZoneIdentifier
        )
        try container.encodeIfPresent(
            startTimeZoneIdentifier,
            forKey: .startTimeZoneIdentifier
        )
        try container.encodeIfPresent(
            endTimeZoneIdentifier,
            forKey: .endTimeZoneIdentifier
        )
        try container.encodeIfPresent(
            deviceTimeZoneIdentifier,
            forKey: .deviceTimeZoneIdentifier
        )
        try container.encodeIfPresent(placeName, forKey: .placeName)
        try container.encode(placeWasRead, forKey: .placeWasRead)
        try container.encode(ownerNameInFrame, forKey: .ownerNameInFrame)
        try container.encodeIfPresent(venueName, forKey: .venueName)
        try container.encode(labels, forKey: .labels)
        try container.encode(assetCount, forKey: .assetCount)
        try container.encodeIfPresent(anniversaryYears, forKey: .anniversaryYears)
        try container.encode(peopleCount, forKey: .peopleCount)
        try container.encode(videoCount, forKey: .videoCount)
        try container.encode(longestVideoSeconds, forKey: .longestVideoSeconds)
        try container.encode(isAfterDark, forKey: .isAfterDark)
        try container.encode(hasFramePastMidnight, forKey: .hasFramePastMidnight)
        try container.encode(memberLocalYearMonths, forKey: .memberLocalYearMonths)
        try container.encodeIfPresent(weekday, forKey: .weekday)
        try container.encodeIfPresent(holiday, forKey: .holiday)
        try container.encodeIfPresent(sceneDescription, forKey: .sceneDescription)
        // Written only when non-empty: a queue of two hundred recipes should
        // not grow an empty array apiece for a fact that mid-pass posts do
        // not have yet.
        if !memberDescriptions.isEmpty {
            try container.encode(memberDescriptions, forKey: .memberDescriptions)
        }
        try container.encode(spanSeconds, forKey: .spanSeconds)
        try container.encodeIfPresent(subjectDayCount, forKey: .subjectDayCount)
        try container.encode(libraryDayCount, forKey: .libraryDayCount)
        try container.encode(favouriteCount, forKey: .favouriteCount)
        try container.encode(largestFaceArea, forKey: .largestFaceArea)
        try container.encode(leadFaceCount, forKey: .leadFaceCount)
        try container.encode(tightestBurstCount, forKey: .tightestBurstCount)
        try container.encode(playedVideoSeconds, forKey: .playedVideoSeconds)
        try container.encodeIfPresent(placeVisitDays, forKey: .placeVisitDays)
        try container.encodeIfPresent(placeVisitCount, forKey: .placeVisitCount)
        try container.encodeIfPresent(
            placeVisitOrdinal, forKey: .placeVisitOrdinal
        )
        try container.encode(placeIsHome, forKey: .placeIsHome)
        try container.encodeIfPresent(
            kilometresFromHome, forKey: .kilometresFromHome
        )
        try container.encode(placeIsFar, forKey: .placeIsFar)
        try container.encode(placeFirstVisit, forKey: .placeFirstVisit)
        try container.encode(placeEverReturned, forKey: .placeEverReturned)
        try container.encodeIfPresent(
            placeHomecomingAfterDays, forKey: .placeHomecomingAfterDays
        )
    }
}

public struct MusicMoodVector: Codable, Hashable, Sendable {
    public var energy: Double
    public var valence: Double
    public var warmth: Double
    public var night: Double

    public init(energy: Double, valence: Double, warmth: Double, night: Double) {
        self.energy = energy
        self.valence = valence
        self.warmth = warmth
        self.night = night
    }
}

public struct PostCandidate: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var clusterID: String
    public var lens: LensType
    public var archetype: PostArchetype
    public var orderedAssetIDs: [String]
    public var cropHints: [String: CropHint]
    public var videoTrims: [String: VideoTrim]
    public var captionInputs: CaptionInputs
    public var musicMood: MusicMoodVector
    public var cohesionScore: Double
    public var noveltySeed: UInt64
    /// Capture events the selected media belongs to, chronological.
    ///
    /// This is the post's CLAIM: "I am a telling of these occasions." A bag —
    /// a month of loose ends, a subject catalogue, a quarter of residue —
    /// makes no such claim, and its cluster says so through
    /// `ClusterCandidate.claimsOccasion`, so this is `nil` for one. What the
    /// bag's frames were nevertheless SHOT at lives in `frameEventIDs`.
    public var eventIDs: [String]?
    /// Capture events the selected media was shot at, whatever the post claims
    /// to be about.
    ///
    /// Two different questions were being asked of one field. "Which occasions
    /// is this post a telling of" decides folding, spacing and re-telling;
    /// "which moments do these frames deliver" decides whether a hero is
    /// redundant and how much novelty a candidate adds. A bag answers the
    /// first with nothing and the second with everything its frames touch, and
    /// collapsing the two is what let a dog catalogue claim eighteen
    /// occasions. `nil` means "not computed" — every reader falls back to
    /// `eventIDs`, which is exactly the old behaviour.
    public var frameEventIDs: [String]?
    /// The shape generation asked for, out of `PostLayout.available`. Shape is
    /// a decision this stage owns, not a derivation the view makes: two cuts of
    /// one occasion that differ only in which frames are in them converge on
    /// one look, and the reader reads that as the same post again.
    /// `nil` means "the natural shape", and is what a post persisted before
    /// this field existed decodes to.
    public var layout: PostLayout?
    /// Whether every selected frame is portrait — `PostLayout.framesTile` over
    /// the frame set, computed at generation because only generation holds the
    /// `AssetRecord`s. Carried rather than derived: `drawnLayout` resolves on
    /// the spec alone, far from any asset store. Stays valid when the ranker
    /// shrinks a post (a subset of an all-portrait set is all-portrait) and is
    /// recomputed by the one pass that grows one (`mergeThinMonthTellings`).
    /// `nil` on candidates persisted before the field existed — read as
    /// "agrees", which preserves those posts' drawn shape.
    public var tileDimensionsAgree: Bool?

    public init(
        id: String,
        clusterID: String,
        lens: LensType,
        archetype: PostArchetype,
        orderedAssetIDs: [String],
        cropHints: [String: CropHint],
        videoTrims: [String: VideoTrim] = [:],
        captionInputs: CaptionInputs,
        musicMood: MusicMoodVector,
        cohesionScore: Double,
        noveltySeed: UInt64,
        eventIDs: [String]? = nil,
        layout: PostLayout? = nil,
        tileDimensionsAgree: Bool? = nil,
        frameEventIDs: [String]? = nil
    ) {
        self.id = id
        self.clusterID = clusterID
        self.lens = lens
        self.archetype = archetype
        self.orderedAssetIDs = orderedAssetIDs
        self.cropHints = cropHints
        self.videoTrims = videoTrims
        self.captionInputs = captionInputs
        self.musicMood = musicMood
        self.cohesionScore = cohesionScore
        self.noveltySeed = noveltySeed
        self.eventIDs = eventIDs
        self.layout = layout
        self.tileDimensionsAgree = tileDimensionsAgree
        self.frameEventIDs = frameEventIDs
    }

    /// The moments this post's frames deliver, whatever it claims to be about.
    /// Falls back to the claim so a candidate minted before the distinction
    /// existed reads exactly as it did.
    public var deliveredEventIDs: [String] {
        frameEventIDs ?? eventIDs ?? []
    }

    /// The shape this candidate will actually be drawn in. A requested shape
    /// the frame set can no longer wear falls back to the natural one — the
    /// ranker shrinks posts on overlap, and a four-frame mosaic cut to two is
    /// not a mosaic any more.
    public var drawnLayout: PostLayout {
        PostLayout.resolve(
            layout,
            archetype: archetype,
            assetIDs: orderedAssetIDs,
            videoTrims: videoTrims,
            framesTile: tileDimensionsAgree ?? true
        )
    }
}

public extension PostLayout {
    /// One place where a requested shape meets the frame set it has to draw.
    /// Both the candidate and the shipped spec resolve through here so the
    /// generator, the ranker's form ledger and the feed cannot disagree.
    static func resolve(
        _ requested: PostLayout?,
        archetype: PostArchetype,
        assetIDs: [String],
        videoTrims: [String: VideoTrim],
        framesTile: Bool
    ) -> PostLayout {
        let frames = assetIDs.count
        let videos = assetIDs.filter { videoTrims[$0] != nil }.count
        let options = available(
            archetype: archetype, frameCount: frames, videoCount: videos,
            framesTile: framesTile
        )
        if let requested, options.contains(requested) { return requested }
        return options.first ?? .single
    }
}

public struct PostCopy: Codable, Hashable, Sendable {
    public var headline: String
    public var subhead: String
    /// WHICH RUNG THESE WORDS CAME FROM: `place`, or `date-day` /
    /// `date-month` / `date-months` / `date-years` / `date-holiday`.
    ///
    /// It named the SENTENCE LIST a writer reached into, and the pass that
    /// spaced sentences apart read it — a shipped headline could not be traced
    /// back to its list from its own text. Both are gone; what a caption is
    /// drawn from is now one of six named facts, and the instruments group by
    /// it (`replay-diag`'s family column) so a roll can be asked how much of
    /// itself is a place and how much is a date.
    ///
    /// Optional because it is nil on posts persisted before the field existed,
    /// and Swift's synthesised `Codable` does not default a missing key.
    public var family: String?

    public init(headline: String, subhead: String, family: String? = nil) {
        self.headline = headline
        self.subhead = subhead
        self.family = family
    }
}

public struct PostProvenance: Codable, Hashable, Sendable {
    public var lens: LensType
    public var clusterID: String
    public var candidateID: String
    /// Capture events whose media this post actually shows. The exposure
    /// ledger keys repetition on these, so a moment already told through one
    /// lens decays every other lens's retelling of it. Optional for pre-v4
    /// persisted posts.
    public var eventIDs: [String]?

    public init(
        lens: LensType,
        clusterID: String,
        candidateID: String,
        eventIDs: [String]? = nil
    ) {
        self.lens = lens
        self.clusterID = clusterID
        self.candidateID = candidateID
        self.eventIDs = eventIDs
    }
}

public struct PostSpec: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var archetype: PostArchetype
    public var orderedAssetIDs: [String]
    public var cropRects: [String: NormalizedRect]
    public var videoTrims: [String: VideoTrim]
    public var headline: String
    public var subhead: String
    public var hashtags: [String]?
    public var trackID: String
    public var seed: UInt64
    public var provenance: PostProvenance
    public var cohesionScore: Double
    /// The shape this post is drawn in. Carried on the spec, not recomputed by
    /// the view, because the ranker may re-shape a post whose occasion has
    /// already worn its natural shape and the feed has to draw the shape that
    /// was actually chosen. `nil` on posts persisted before the field existed;
    /// read it through `drawnLayout`, never directly.
    public var layout: PostLayout?
    /// Whether every frame is portrait — see `PostCandidate.tileDimensionsAgree`.
    /// Carried on the spec so `drawnLayout` can refuse tiles for a post whose
    /// dimensions disagree without reaching for an asset store the view does
    /// not have. `nil` on posts persisted before the field existed — read as
    /// "agrees", so their drawn shape does not shift under the reader.
    public var tileDimensionsAgree: Bool?

    /// True when the caption names nothing the reader cannot already see.
    ///
    /// The writer has always known this. `occasionCopy` runs a ladder of
    /// branches, each guarded by the evidence it needs, and when every one
    /// declines it falls through to an archetype template whose own comment
    /// reads "when there is nothing to say, say the date and stop". That is a
    /// finding about the POST, not about the writer — the pipeline gave a
    /// whole full-bleed page to something it cannot describe — and it was
    /// computed and discarded 49 times in the shipped feed.
    ///
    /// Recorded here so selection can read it. Deliberately only RECORDED:
    /// what a downstream stage does about it is that stage's decision, and
    /// the solo-hero gate is owned elsewhere.
    ///
    /// `nil` on posts written before the field existed, which is not the same
    /// as `false` — consumers must treat it as unknown.
    public var captionNamesNothing: Bool?

    /// See `PostCopy.family`. Carried on the spec because the pass that spaces
    /// sentences runs over the shipped feed, long after the writer that chose
    /// this one, and a shipped headline cannot be traced back to its list from
    /// its own text. `nil` on posts written before the field existed and on
    /// copy that came from a template rather than a list — both mean "fall
    /// back to the skeleton", which is what the pass did for everything.
    public var captionFamily: String?

    /// The facts this post's copy was written from.
    ///
    /// CARRIED ON THE SPEC SO A CAPTION CAN BE REWRITTEN WITHOUT A PIPELINE
    /// PASS. Until now `captionInputs` lived only on `PostCandidate`, which
    /// exists only inside a `ReplayPipelineOutput`, which exists only while a
    /// pass is running. That is why the app could not act on the describer
    /// arriving after a feed was already built: the queue loaded from disk had
    /// the words but not the facts behind them, so the only way to re-caption
    /// was to re-rank the whole feed — which moves posts the reader has
    /// already read. With this here, a caption pass costs one template call.
    ///
    /// `nil` on posts persisted before the field existed, which is why it is
    /// Optional and not defaulted: Swift's synthesized decoder throws on a
    /// missing key rather than falling back to a default, and a non-optional
    /// addition here would silently reindex every library already on a phone.
    public var captionInputs: CaptionInputs?

    public init(
        id: String,
        archetype: PostArchetype,
        orderedAssetIDs: [String],
        cropRects: [String: NormalizedRect],
        videoTrims: [String: VideoTrim] = [:],
        headline: String,
        subhead: String,
        hashtags: [String]? = nil,
        trackID: String,
        seed: UInt64,
        provenance: PostProvenance,
        cohesionScore: Double,
        layout: PostLayout? = nil,
        tileDimensionsAgree: Bool? = nil,
        captionNamesNothing: Bool? = nil,
        captionFamily: String? = nil,
        captionInputs: CaptionInputs? = nil
    ) {
        self.captionInputs = captionInputs
        self.id = id
        self.archetype = archetype
        self.orderedAssetIDs = orderedAssetIDs
        self.cropRects = cropRects
        self.videoTrims = videoTrims
        self.headline = headline
        self.subhead = subhead
        self.hashtags = hashtags
        self.trackID = trackID
        self.seed = seed
        self.provenance = provenance
        self.cohesionScore = cohesionScore
        self.layout = layout
        self.tileDimensionsAgree = tileDimensionsAgree
        self.captionNamesNothing = captionNamesNothing
        self.captionFamily = captionFamily
    }

    /// The shape the feed draws this post in.
    public var drawnLayout: PostLayout {
        PostLayout.resolve(
            layout,
            archetype: archetype,
            assetIDs: orderedAssetIDs,
            videoTrims: videoTrims,
            framesTile: tileDimensionsAgree ?? true
        )
    }
}

public struct TellingRecord: Codable, Hashable, Sendable {
    public var seed: UInt64
    public var openingAssetID: String
    public var headline: String
    public var assetIDs: Set<String>
    /// Whether the reader actually reached this telling.
    ///
    /// A telling is banked the moment its post is ranked, but a streamed pass
    /// ranks its whole feed over and over while the library is still being
    /// scored, and most of what it ranks is dropped again on the next rerun.
    /// Banking those anyway retired their occasion from generation for good
    /// (see `prioritizedGenerationClusters`), which is how a real device pass
    /// ended with 117 occasions marked told and holding no post at all.
    ///
    /// So the flag, not the mere existence of a record, is what says the
    /// occasion has been spent — together with the queue check in
    /// `RefreshEngine.deliveredHistory(in:)`.
    public var wasSeen: Bool

    public init(
        seed: UInt64,
        openingAssetID: String,
        headline: String,
        assetIDs: Set<String>,
        wasSeen: Bool = false
    ) {
        self.seed = seed
        self.openingAssetID = openingAssetID
        self.headline = headline
        self.assetIDs = assetIDs
        self.wasSeen = wasSeen
    }

    // Hand-written so a snapshot written before the flag existed still
    // decodes — there is a real feed on a real phone and it must not fail to
    // load. Old records default to NOT seen, which is the safe reading rather
    // than the generous one: `deliveredHistory` independently vouches for
    // every telling whose post the queue still carries, so nothing actually
    // in the feed is forgotten, and the records that only ever existed as
    // bookkeeping release the occasions they were holding down.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        seed = try container.decode(UInt64.self, forKey: .seed)
        openingAssetID = try container.decode(String.self, forKey: .openingAssetID)
        headline = try container.decode(String.self, forKey: .headline)
        assetIDs = try container.decode(Set<String>.self, forKey: .assetIDs)
        wasSeen = try container.decodeIfPresent(Bool.self, forKey: .wasSeen) ?? false
    }
}

public struct DateRange: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public func contains(_ date: Date) -> Bool {
        date >= start && date <= end
    }
}

public struct FeedState: Codable, Hashable, Sendable {
    public var queue: [PostSpec]
    public var tellingHistory: [String: [TellingRecord]]
    public var likedPostIDs: Set<String>
    public var hiddenAssetIDs: Set<String>
    public var excludedDateRanges: [DateRange]
    public var lastShownPositions: [String: Int]
    /// Streaming reveal progress for the first indexing pass (see
    /// StreamingRevealPolicy); nil once the pass completes, and on states
    /// persisted before streaming existed.
    public var streamingReveal: StreamingRevealState?
    /// Posts the reader dismissed outright ("hide this"), as opposed to
    /// `hiddenAssetIDs`, which condemns the media itself.
    ///
    /// Core needs this because it is the only exclusion the App used to apply
    /// on its own, in a second ranking pass, and dropping that pass would
    /// otherwise turn "hide" from *replace the post* into *leave a hole*: the
    /// ranker can only backfill a slot it knows is empty before it selects.
    /// nil on every state persisted before this field existed, and read
    /// everywhere as "no posts hidden".
    public var hiddenPostIDs: Set<String>?
    /// Which pipeline RULES minted the retained queue. nil on every state
    /// persisted before the field existed. When it differs from
    /// `PipelineRules.epoch` the rerun retires the retained queue WHOLE —
    /// the read prefix included — and re-mints it under the rules that now
    /// hold. THE EPOCH OUTRANKS THE LOCK: a post's grouping is frozen at
    /// mint, so a queue carried across a rules change is a museum of the
    /// defects the change exists to remove, and the reveal's promise ("this
    /// does not move under your thumb") is an in-session promise that an
    /// epoch bump — once per rules generation, on the first rerun after an
    /// install — is not asked to keep. The owner's verdict, verbatim: "who
    /// cares about a feed built on the wrong things". This doc said the
    /// opposite for a while ("the revealed prefix keeps the reveal's
    /// promise, the unseen tail re-mints"); the code has always emptied the
    /// queue, and the code is the doctrine. Nothing the reader chose is
    /// touched: likes, hides, exclusions and `tellingHistory` all live on
    /// their own fields, and signals are evidence rather than rules, so the
    /// re-mint uses every frame scored so far. See `ReplayPipeline.run`,
    /// where the retirement is made, for the two narrower keys that were
    /// tried first and why both were wrong.
    public var rulesEpoch: Int?

    /// THE READER'S CHOICES OUTLIVE THE FEED THEY WERE MADE IN.
    ///
    /// Every field is read on its own and falls back to its default, so no
    /// one field can take the others down with it. That asymmetry is the
    /// whole point: `queue` is by far the largest and fastest-changing thing
    /// here — `PostSpec` gains fields most runs — while `hiddenAssetIDs` and
    /// `excludedDateRanges` are the reader's NEVER-SHOW choices and
    /// `likedPostIDs` is the only thing in the feed they made by hand. Under
    /// the synthesized decoder a single new `PostSpec` field made all of them
    /// undecodable together, and the recovery path then threw the lot away.
    /// Now the worst case is that the queue rebuilds itself from signals that
    /// are still on disk — invisible to the reader — while what they hid
    /// stays hidden and what they liked stays liked.
    ///
    /// A caught error here is age or corruption in ONE field; the file-level
    /// answer to a genuinely unreadable index still lives in
    /// `AppPersistence.load()`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func lenient<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        queue = lenient(.queue, [])
        tellingHistory = lenient(.tellingHistory, [:])
        likedPostIDs = lenient(.likedPostIDs, [])
        hiddenAssetIDs = lenient(.hiddenAssetIDs, [])
        excludedDateRanges = lenient(.excludedDateRanges, [])
        lastShownPositions = lenient(.lastShownPositions, [:])
        streamingReveal = (
            try? container.decodeIfPresent(
                StreamingRevealState.self, forKey: .streamingReveal
            )
        ) ?? nil
        hiddenPostIDs = (
            try? container.decodeIfPresent(
                Set<String>.self, forKey: .hiddenPostIDs
            )
        ) ?? nil
        rulesEpoch = (
            try? container.decodeIfPresent(Int.self, forKey: .rulesEpoch)
        ) ?? nil
    }

    public init(
        queue: [PostSpec] = [],
        tellingHistory: [String: [TellingRecord]] = [:],
        likedPostIDs: Set<String> = [],
        hiddenAssetIDs: Set<String> = [],
        excludedDateRanges: [DateRange] = [],
        lastShownPositions: [String: Int] = [:],
        streamingReveal: StreamingRevealState? = nil,
        hiddenPostIDs: Set<String>? = nil,
        rulesEpoch: Int? = nil
    ) {
        self.queue = queue
        self.tellingHistory = tellingHistory
        self.likedPostIDs = likedPostIDs
        self.hiddenAssetIDs = hiddenAssetIDs
        self.excludedDateRanges = excludedDateRanges
        self.lastShownPositions = lastShownPositions
        self.streamingReveal = streamingReveal
        self.hiddenPostIDs = hiddenPostIDs
        self.rulesEpoch = rulesEpoch
    }

    /// THE MINT'S HALF OF THIS STATE, CARRIED ONTO THE READER'S HALF.
    ///
    /// A rerun's output state descends from the input state, so it carries
    /// stale copies of everything the reader may have changed while the pass
    /// ran — likes, hidden assets, excluded ranges, the reveal cursor. So the
    /// App never assigns `output.state` whole; it moves across exactly the
    /// fields the pipeline OWNS and leaves the reader's as the reader left
    /// them.
    ///
    /// That list lives HERE, and not at the call site, because it is a
    /// contract rather than a convenience — and it was wrong for its whole
    /// life. `rulesEpoch` was minted by every run and persisted by none, so
    /// the next run read nil, decided the queue predated the current rules,
    /// and retired it. Every pass. The retirement's own protections could not
    /// see it: the locked ids were held against an already-emptied queue, and
    /// a re-minted post gets a new content-derived id, so the reveal pruned
    /// the reader's locked prefix as "media condemned" and said nothing. One
    /// function and one test now, so the next field added to the mint cannot
    /// go missing the same way.
    public func carryingPipelineResult(_ minted: FeedState) -> FeedState {
        var carried = self
        carried.queue = minted.queue
        carried.tellingHistory = minted.tellingHistory
        carried.lastShownPositions = minted.lastShownPositions
        carried.rulesEpoch = minted.rulesEpoch
        return carried
    }
}

// MARK: - Music and ranking

public struct MusicTrack: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var filename: String
    /// The recording artist. Optional because older manifests predate the
    /// field, but when present the sequence planner uses it to stop two
    /// neighbouring posts drawing on the same artist — with a catalogue where
    /// one artist supplies more than half the tracks, distinct ids alone still
    /// read as the same song twice.
    public var artist: String?
    public var moodTags: [String]
    public var bpm: Int
    public var energy: Double
    public var valence: Double
    public var loopable: Bool
    public var license: String
    public var attribution: String?

    public init(
        id: String,
        filename: String,
        artist: String? = nil,
        moodTags: [String],
        bpm: Int,
        energy: Double,
        valence: Double,
        loopable: Bool,
        license: String,
        attribution: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.artist = artist
        self.moodTags = moodTags
        self.bpm = bpm
        self.energy = energy
        self.valence = valence
        self.loopable = loopable
        self.license = license
        self.attribution = attribution
    }
}

public struct RankingBreakdown: Codable, Hashable, Sendable {
    public var candidateID: String
    public var total: Double
    public var components: [String: Double]
    public var rejectedReasons: [String]

    public init(
        candidateID: String,
        total: Double,
        components: [String: Double],
        rejectedReasons: [String] = []
    ) {
        self.candidateID = candidateID
        self.total = total
        self.components = components
        self.rejectedReasons = rejectedReasons
    }
}

// MARK: - Synthetic/eval records

public struct AssetGroundTruth: Codable, Hashable, Sendable {
    public var assetID: String
    public var isJunk: Bool
    public var isGold: Bool
    public var eventID: String
    public var expectedLens: LensType?

    public init(
        assetID: String,
        isJunk: Bool,
        isGold: Bool,
        eventID: String,
        expectedLens: LensType? = nil
    ) {
        self.assetID = assetID
        self.isJunk = isJunk
        self.isGold = isGold
        self.eventID = eventID
        self.expectedLens = expectedLens
    }
}

public struct SyntheticLibrary: Codable, Hashable, Sendable {
    public var name: String
    public var assets: [AssetRecord]
    public var signals: [String: VisionSignals]
    public var groundTruth: [String: AssetGroundTruth]
    public var namedPlaces: [String: String]
    public var referenceDate: Date

    public init(
        name: String,
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        groundTruth: [String: AssetGroundTruth],
        namedPlaces: [String: String] = [:],
        referenceDate: Date
    ) {
        self.name = name
        self.assets = assets
        self.signals = signals
        self.groundTruth = groundTruth
        self.namedPlaces = namedPlaces
        self.referenceDate = referenceDate
    }
}

public struct IndexSnapshot: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var assets: [AssetRecord]
    public var signals: [String: VisionSignals]
    public var decisions: [AssetDecision]

    public init(
        schemaVersion: Int = 1,
        exportedAt: Date = Date(),
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        decisions: [AssetDecision]
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.assets = assets
        self.signals = signals
        self.decisions = decisions
    }
}
