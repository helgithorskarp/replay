import Foundation

// MARK: - Library inputs

/// What several copies of a value have in common. Nobody changes it: whoever wants another
/// one makes another one.
final class Shared<Fields: Sendable>: Sendable {
    let fields: Fields
    init(_ fields: Fields) { self.fields = fields }
}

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
    /// A page Replay drew and the reader saved back to Photos.
    case madeByReplay
    /// Its file names a maker and holds nothing of a shot (`FileHead`): a scanner or the
    /// machine of a photo lab, or a very old phone. By itself it says nothing about a
    /// picture, and only `SavingSession` asks for it.
    case scanned
}

public struct AssetRecord: Codable, Hashable, Identifiable, Sendable {
    /// Its copies share what they say until one of them says something else. A feed is made
    /// with dozens of lists of all photographs, and each would hold a quarter of a kilobyte
    /// for every one.
    private var all: Shared<Fields>

    struct Fields: Codable, Hashable, Sendable {
        var stableID: String
        var creationDate: Date
        var coordinate: Coordinate?
        /// An IANA identifier read from capture metadata when available. Core falls
        /// back to the configured device timezone and never performs geocoding.
        var timeZoneIdentifier: String?
        var mediaType: MediaType
        var duration: TimeInterval
        var pixelWidth: Int
        var pixelHeight: Int
        var isFavorite: Bool
        var isScreenshot: Bool
        var burstID: String?
        var sourceHints: Set<SourceHint>
        /// Whether the file's own header names the camera that shot it (EXIF Make for
        /// stills, the QuickTime make and model keys for video). A strong junk signal,
        /// since most headerless files are saves and re-encodes, but evidence only:
        /// AirDropped and messaged photographs from friends lose their headers too.
        /// `nil` means not yet read; treat it as unknown, not as absent.
        var hasCameraMetadata: Bool?
        /// The clock the header names, in minutes east of Greenwich, where a camera wrote no
        /// place. Only the words of a post read it (`ReplayMath.captionTimeZoneIdentifier`):
        /// what is told together and where it stands does not depend on which files were read.
        var headerClock: Int?
        /// Whether Photos says that a chat app edited it last: a caption, a sticker, a pasted
        /// head. It comes with the library's own list and is only half a sign
        /// (`ProvenanceVerdict.Evidence.putOnTop`). `nil` where nothing says so.
        var wasEditedInAChatApp: Bool?
        /// The zone of a place close by, for a picture without one. Filled once per pass
        /// (`HeaderClock.besidePlaces`) and, like `cameraHeaderLikelihood`, never saved.
        var zoneOfPlaceBeside: String?
        var awayFromPlace: TimeInterval = .infinity
        /// The zone they are travelling in, for a picture of this journey that has no place
        /// (`HomeClock`). Filled once per pass and never saved either.
        var journeyZone: String?
        /// P(the original names a camera), estimated from what the Photos database can
        /// answer without the original (see `CameraHeaderPrior`). Filled once per pass
        /// for unread headers, and for the missing ones a library loses from its own
        /// pictures (see `LostHeaders`), which it turns back into a question.
        ///
        /// Not persisted (absent from `CodingKeys`): it is a derivation from this
        /// pass's inputs. It is never promoted into `hasCameraMetadata`, so every rule
        /// that convicts on a missing header keeps reading `nil`.
        var cameraHeaderLikelihood: Double?

        /// Explicit so `cameraHeaderLikelihood` and `zoneOfPlaceBeside` stay out of the
        /// persisted index.
        /// Every other stored property is listed; adding one without listing it
        /// here silently drops it from the checkpoint.
        private enum CodingKeys: String, CodingKey {
            case stableID, creationDate, coordinate, timeZoneIdentifier, mediaType
            case duration, pixelWidth, pixelHeight, isFavorite, isScreenshot
            case burstID, sourceHints, hasCameraMetadata
            case headerClock = "clock"
            case wasEditedInAChatApp = "chatEdit"
        }
    }

    private mutating func change(_ edit: (inout Fields) -> Void) {
        var fields = all.fields
        edit(&fields)
        all = Shared(fields)
    }

    public init(from decoder: Decoder) throws { all = Shared(try Fields(from: decoder)) }
    public func encode(to encoder: Encoder) throws { try all.fields.encode(to: encoder) }
    public func hash(into hasher: inout Hasher) { hasher.combine(all.fields) }
    public static func == (one: Self, other: Self) -> Bool {
        one.all === other.all || one.all.fields == other.all.fields
    }

    public var stableID: String {
        get { all.fields.stableID } set { change { $0.stableID = newValue } }
    }
    public var creationDate: Date {
        get { all.fields.creationDate } set { change { $0.creationDate = newValue } }
    }
    public var coordinate: Coordinate? {
        get { all.fields.coordinate } set { change { $0.coordinate = newValue } }
    }
    public var timeZoneIdentifier: String? {
        get { all.fields.timeZoneIdentifier } set { change { $0.timeZoneIdentifier = newValue } }
    }
    public var mediaType: MediaType {
        get { all.fields.mediaType } set { change { $0.mediaType = newValue } }
    }
    public var duration: TimeInterval {
        get { all.fields.duration } set { change { $0.duration = newValue } }
    }
    public var pixelWidth: Int {
        get { all.fields.pixelWidth } set { change { $0.pixelWidth = newValue } }
    }
    public var pixelHeight: Int {
        get { all.fields.pixelHeight } set { change { $0.pixelHeight = newValue } }
    }
    public var isFavorite: Bool {
        get { all.fields.isFavorite } set { change { $0.isFavorite = newValue } }
    }
    public var isScreenshot: Bool {
        get { all.fields.isScreenshot } set { change { $0.isScreenshot = newValue } }
    }
    public var burstID: String? {
        get { all.fields.burstID } set { change { $0.burstID = newValue } }
    }
    public var sourceHints: Set<SourceHint> {
        get { all.fields.sourceHints } set { change { $0.sourceHints = newValue } }
    }
    public var hasCameraMetadata: Bool? {
        get { all.fields.hasCameraMetadata } set { change { $0.hasCameraMetadata = newValue } }
    }
    public var headerClock: Int? {
        get { all.fields.headerClock } set { change { $0.headerClock = newValue } }
    }
    public var wasEditedInAChatApp: Bool? {
        get { all.fields.wasEditedInAChatApp } set { change { $0.wasEditedInAChatApp = newValue } }
    }
    var zoneOfPlaceBeside: String? {
        get { all.fields.zoneOfPlaceBeside } set { change { $0.zoneOfPlaceBeside = newValue } }
    }
    var awayFromPlace: TimeInterval {
        get { all.fields.awayFromPlace } set { change { $0.awayFromPlace = newValue } }
    }
    var journeyZone: String? {
        get { all.fields.journeyZone } set { change { $0.journeyZone = newValue } }
    }
    public var cameraHeaderLikelihood: Double? {
        get { all.fields.cameraHeaderLikelihood }
        set { change { $0.cameraHeaderLikelihood = newValue } }
    }

    public var id: String { stableID }
    /// The clock its day is said by, on every page and in every file it leaves in: where it
    /// was taken, or as the camera's own clock stood. Nil is the phone's.
    public var spokenTimeZone: TimeZone? {
        ReplayMath.captionTimeZoneIdentifier(for: self).flatMap(TimeZone.init(identifier:))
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
        // What is not a number ends the app where it is counted with, and the whole
        // index can no longer be saved: JSON has no word for it. A broken position
        // tag is a photograph without one, a broken length a clip that cannot play.
        all = Shared(Fields(
            stableID: stableID,
            creationDate: creationDate,
            coordinate: coordinate.flatMap {
                $0.latitude.isFinite && $0.longitude.isFinite ? $0 : nil
            },
            timeZoneIdentifier: timeZoneIdentifier,
            mediaType: mediaType,
            duration: duration.isFinite ? duration : 0,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            isFavorite: isFavorite,
            isScreenshot: isScreenshot,
            burstID: burstID,
            sourceHints: sourceHints,
            hasCameraMetadata: hasCameraMetadata
        ))
    }

    public var pixelArea: Int {
        let result = pixelWidth.multipliedReportingOverflow(by: pixelHeight)
        return result.overflow ? .max : max(0, result.partialValue)
    }
}

extension AssetRecord.Fields {
    /// A field added here must never cost a user their index.
    ///
    /// The synthesized decoder throws on a missing key, so one non-optional
    /// addition would make every existing index undecodable, and
    /// `AppPersistence.load()` answers that by quarantining it and starting empty.
    /// So every field with a sensible default is read with `decodeIfPresent`; only
    /// identity and moment are required. A present key of the wrong type still
    /// throws, which is corruption and belongs in the recovery path. See
    /// `PersistedReplayState.init(from:)`.
    init(from decoder: Decoder) throws {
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
        headerClock = try container.decodeIfPresent(Int.self, forKey: .headerClock)
        wasEditedInAChatApp = try container.decodeIfPresent(
            Bool.self, forKey: .wasEditedInAChatApp
        )
        // Never persisted; see the property's own note.
        cameraHeaderLikelihood = nil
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

    var isFinite: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite
    }
}

private extension Array where Element == Double {
    /// A print with a hole in it is no print.
    var ifFinite: [Double] { allSatisfy(\.isFinite) ? self : [] }
}

public struct SceneLabel: Codable, Hashable, Sendable {
    public var label: String
    public var confidence: Double

    public init(_ label: String, confidence: Double) {
        self.label = label.lowercased()
        self.confidence = confidence.isFinite ? confidence : 0
    }
}

public struct VideoFrameSignal: Codable, Hashable, Sendable {
    public var time: TimeInterval
    public var aestheticScore: Double
    public var isUtility: Bool
    public var faceRects: [NormalizedRect]
    public var sceneLabels: [SceneLabel]
    public var featureVector: [Double]
    /// Optional so that checkpoints without text analysis still decode. New App
    /// analyses always populate both text fields.
    public var textRegionCount: Int?
    public var textRegionCoverage: Double?

    /// Missing keys default, for the reason at `VisionSignals.init(from:)`: this
    /// type sits inside the signals map, so a strict field here would make the
    /// whole map undecodable. `time` stays required, since it says which frame
    /// this is.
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
        // Not read, though older files have it: a clip is compared by its own
        // print and never by the print of each frame that was looked at, and a
        // dozen of them for every clip were half of a big library's index.
        featureVector = []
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
        self.time = time.isFinite ? time : 0
        self.aestheticScore = aestheticScore.isFinite ? aestheticScore : 0
        self.isUtility = isUtility
        self.faceRects = faceRects.filter(\.isFinite)
        self.sceneLabels = sceneLabels
        self.featureVector = featureVector.ifFinite
        self.textRegionCount = textRegionCount.map { max(0, $0) }
        self.textRegionCoverage = textRegionCoverage.map {
            min(1, max(0, $0))
        }
    }
}

/// One line of text Vision read out of one frame, with the confidence of its
/// top candidate. The confidence is the admission argument: lines read at 1.0
/// and at 0.5 are different populations, and the lower one holds misreadings.
public struct RecognizedTextLine: Codable, Hashable, Sendable {
    public var text: String
    public var confidence: Double

    public init(text: String, confidence: Double) {
        self.text = text
        self.confidence = min(1, max(0, confidence))
    }
}

public struct VisionSignals: Codable, Hashable, Sendable {
    /// As in `AssetRecord`: copies share it.
    private var all: Shared<Fields>

    struct Fields: Codable, Hashable, Sendable {
        var assetID: String
        /// Normalized to 0...1 by the App adapter.
        var aestheticScore: Double
        var isUtility: Bool
        var faceRects: [NormalizedRect]
        var sceneLabels: [SceneLabel]
        /// Its whole print from the file beside the index stands in for the short one
        /// while a feed is made.
        var look: Look
        var videoFrames: [VideoFrameSignal]
        /// Bounding-box statistics from Vision text detection: geometry only, to tell a
        /// small real-world sign from a screen, document or text-heavy meme.
        var textRegionCount: Int?
        var textRegionCoverage: Double?
        /// The text `VNRecognizeTextRequest` read in this frame at index time.
        ///
        /// Unlike the geometry above this stores words. They stay on the device and
        /// this package makes no network calls. They are evidence, not copy: no caption
        /// may print a line from here. `RecognizedTextGate` admits a phrase only when
        /// several independent reads agree, because full-confidence misreadings happen.
        ///
        /// `nil` means the frame was never read: an older index, or a frame the
        /// provenance gate refused.
        var recognizedText: [RecognizedTextLine]?
        /// The longest side, in pixels, of the image `recognizedText` was read from.
        ///
        /// The same photograph reads differently at different resolutions, and a small
        /// derivative loses many lines, so this records which was asked and tells a
        /// later pass which frames are still owed a full read. `nil` means an older
        /// index or a frame never read.
        var textReadLongestSide: Double?
        /// The colour the whole frame averages to, in linear light: three channels,
        /// 0...1, from a 16x16 box downsample.
        ///
        /// Used for the plate behind a multi-photograph page (`PlateColor.derived`),
        /// where working in linear light rather than HSV matters at very low
        /// luminance. `nil` means an older index or a frame never scored from pixels,
        /// and the plate falls back to neutral.
        var meanLinearRGB: [Double]?
        /// What a crop may not lose, measured only for photographs a finished feed
        /// shows. `nil` means not measured, and the photograph is then drawn whole.
        var framing: PhotoFraming?
        /// How well the people in this picture came out: `FaceQuality.of` over the
        /// faces it is of. `nil` means nobody in it, a clip, or an older index, and
        /// then no take is called the better one on account of its faces.
        var faceQuality: Double?
        /// Who smiles in it. Asked only of takes a finished feed chooses between, so
        /// `nil` means nobody asked, and nothing is chosen by it.
        var expression: FaceExpression?
        /// True for a clip of which one moment was looked at, while somebody was
        /// waiting for their first feed. It still has its other moments coming: before
        /// it is shown, or behind the reader.
        var isGlance: Bool?
        /// 1 where somebody stands in for the faces of a library whose faces do not show
        /// (`FacesThatDoNotShow`). It lives as long as one arrangement and is in no file.
        var peopleWithoutAFace = 0

        private enum CodingKeys: String, CodingKey {
            case assetID, aestheticScore, isUtility, faceRects, sceneLabels
            case look = "featureVector"
            case videoFrames, textRegionCount, textRegionCoverage, recognizedText
            case textReadLongestSide, meanLinearRGB, framing, faceQuality, expression
            case isGlance
        }
    }

    private mutating func change(_ edit: (inout Fields) -> Void) {
        var fields = all.fields
        edit(&fields)
        all = Shared(fields)
    }

    public init(from decoder: Decoder) throws { all = Shared(try Fields(from: decoder)) }
    public func encode(to encoder: Encoder) throws { try all.fields.encode(to: encoder) }
    public func hash(into hasher: inout Hasher) { hasher.combine(all.fields) }
    public static func == (one: Self, other: Self) -> Bool {
        one.all === other.all || one.all.fields == other.all.fields
    }

    public var assetID: String {
        get { all.fields.assetID } set { change { $0.assetID = newValue } }
    }
    public var aestheticScore: Double {
        get { all.fields.aestheticScore } set { change { $0.aestheticScore = newValue } }
    }
    public var isUtility: Bool {
        get { all.fields.isUtility } set { change { $0.isUtility = newValue } }
    }
    public var faceRects: [NormalizedRect] {
        get { all.fields.faceRects } set { change { $0.faceRects = newValue } }
    }
    public var sceneLabels: [SceneLabel] {
        get { all.fields.sceneLabels } set { change { $0.sceneLabels = newValue } }
    }
    var look: Look {
        get { all.fields.look } set { change { $0.look = newValue } }
    }
    public var videoFrames: [VideoFrameSignal] {
        get { all.fields.videoFrames } set { change { $0.videoFrames = newValue } }
    }
    public var textRegionCount: Int? {
        get { all.fields.textRegionCount } set { change { $0.textRegionCount = newValue } }
    }
    public var textRegionCoverage: Double? {
        get { all.fields.textRegionCoverage } set { change { $0.textRegionCoverage = newValue } }
    }
    public var recognizedText: [RecognizedTextLine]? {
        get { all.fields.recognizedText } set { change { $0.recognizedText = newValue } }
    }
    public var textReadLongestSide: Double? {
        get { all.fields.textReadLongestSide } set { change { $0.textReadLongestSide = newValue } }
    }
    public var meanLinearRGB: [Double]? {
        get { all.fields.meanLinearRGB } set { change { $0.meanLinearRGB = newValue } }
    }
    public var framing: PhotoFraming? {
        get { all.fields.framing } set { change { $0.framing = newValue } }
    }
    public var faceQuality: Double? {
        get { all.fields.faceQuality } set { change { $0.faceQuality = newValue } }
    }
    public var expression: FaceExpression? {
        get { all.fields.expression } set { change { $0.expression = newValue } }
    }
    public var isGlance: Bool? {
        get { all.fields.isGlance } set { change { $0.isGlance = newValue } }
    }
    var peopleWithoutAFace: Int {
        get { all.fields.peopleWithoutAFace } set { change { $0.peopleWithoutAFace = newValue } }
    }

    /// A normalized synthetic or Vision-derived vector used only for distance.
    public var featureVector: [Double] {
        get { look.values }
        set { look = .short(newValue) }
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
        recognizedText: [RecognizedTextLine]? = nil,
        textReadLongestSide: Double? = nil,
        meanLinearRGB: [Double]? = nil,
        framing: PhotoFraming? = nil,
        faceQuality: Double? = nil
    ) {
        all = Shared(Fields(
            assetID: assetID,
            aestheticScore: min(1, max(0, aestheticScore)),
            isUtility: isUtility,
            faceRects: faceRects.filter(\.isFinite),
            sceneLabels: Array(sceneLabels.sorted { $0.confidence > $1.confidence }.prefix(10)),
            look: .short(featureVector.ifFinite),
            videoFrames: videoFrames,
            textRegionCount: textRegionCount.map { max(0, $0) },
            textRegionCoverage: textRegionCoverage.map { min(1, max(0, $0)) },
            recognizedText: recognizedText,
            textReadLongestSide: textReadLongestSide.map { max(0, $0) },
            meanLinearRGB: meanLinearRGB.flatMap {
                $0.count == 3 && $0.allSatisfy(\.isFinite)
                    ? $0.map { min(1, max(0, $0)) } : nil
            },
            framing: framing,
            faceQuality: faceQuality.flatMap { $0.isFinite ? $0 : nil }
        ))
    }

    /// How many people it shows, as far as faces tell. Whoever asks where a face is,
    /// how large, or whether two pictures show the same faces, asks `faceRects`.
    public var faceCount: Int {
        faceRects.isEmpty ? peopleWithoutAFace : faceRects.count
    }

    /// Somebody whose face fills this share of the frame, or who shows none in a library
    /// where nobody does: how near they are, nobody can say.
    func hasSomebody(filling area: Double) -> Bool {
        peopleWithoutAFace > 0
            || faceRects.contains { $0.width * $0.height >= area }
    }

    /// The fraction of the frame a face has to fill to count as someone in the room
    /// rather than a face that happens to be in the picture. An area and not a
    /// count, so a page of small card portraits does not qualify.
    /// `EventSegmenter.isDocumentationScene` and `M2VisionPolicy` use it too.
    public static let bigFaceMinimumArea = 0.018

    /// True when at least one face fills `bigFaceMinimumArea` of the frame. This is
    /// the one content signal the junk rules treat as provenance-grade: screenshots
    /// and receipts do not have a face that large.
    public var hasBigFace: Bool {
        faceRects.contains { $0.width * $0.height >= Self.bigFaceMinimumArea }
    }
}

extension VisionSignals.Fields {
    /// A field added here must never cost a user their library's signals.
    ///
    /// Recomputing them means running Vision over every asset again. A non-optional
    /// addition would make every stored signal undecodable and force that, so new
    /// fields are read with `decodeIfPresent` and filled as assets are rescored.
    /// `assetID` stays required: a signal about nothing cannot be keyed.
    init(from decoder: Decoder) throws {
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
        look = try container.decodeIfPresent(
            Look.self, forKey: .look
        ) ?? .short([])
        videoFrames = try container.decodeIfPresent(
            [VideoFrameSignal].self, forKey: .videoFrames
        ) ?? []
        textRegionCount = try container.decodeIfPresent(
            Int.self, forKey: .textRegionCount
        )
        textRegionCoverage = try container.decodeIfPresent(
            Double.self, forKey: .textRegionCoverage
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
        framing = try container.decodeIfPresent(
            PhotoFraming.self, forKey: .framing
        )
        faceQuality = try container.decodeIfPresent(
            Double.self, forKey: .faceQuality
        )
        expression = try container.decodeIfPresent(
            FaceExpression.self, forKey: .expression
        )
        isGlance = try container.decodeIfPresent(Bool.self, forKey: .isGlance)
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

/// One contiguous stretch of shooting, bounded by capture rhythm, place changes
/// and visual discontinuity, computed once before any lens. Lenses aggregate
/// whole events, so a post cannot mix media from unrelated occasions.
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
    /// An afternoon of scanning. See `SavingSession`.
    var isOfPrints: Bool { localDayKey.hasSuffix(SavingSession.mark) }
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
    /// Whether this cluster claims to be about an occasion at all.
    ///
    /// `false` marks a month bag, subject catalogue or residue collection, whose
    /// `eventIDs == nil` is deliberate; `nil` means unknown, so post assembly may
    /// work it out from the frames. Re-deriving events for a catalogue would make
    /// it a hub in the budget wall's union-find. Optional because synthesised
    /// `Codable` does not default missing keys on persisted values.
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

/// The shape a post is drawn in, the feed's whole visual vocabulary.
///
/// It lives in Core because two stages need the same answer: the feed draws it
/// and the ranker spreads it across an occasion's tellings.
public enum PostLayout: String, Codable, CaseIterable, Sendable {
    /// One frame, full bleed. The held look.
    case single
    /// Tiles, two to a row. The contact sheet.
    case mosaic
    /// One frame per page. The walk-through.
    case carousel

    /// Tiles a mosaic page aims for. `pages` balances the post across whole pages,
    /// so twelve frames are 4+4+4 and ten are 4+3+3.
    public static let mosaicTileTarget = 4
    /// Fewest frames worth tiling. Two half-width full-height strips letterbox
    /// portrait photographs badly, and a camera roll is mostly portrait.
    public static let mosaicMinimumFrames = 3

    /// Whether a frame set's dimensions agree well enough to tile.
    ///
    /// A mosaic tile is a portrait box, so only a portrait frame fills one; a
    /// landscape or square photograph floats in blurred bands. Every frame must be
    /// portrait.
    public static func framesTile(dimensions: [(width: Int, height: Int)]) -> Bool {
        !dimensions.isEmpty && dimensions.allSatisfy { $0.height > $0.width }
    }

    public static func of(archetype: PostArchetype, frameCount: Int) -> PostLayout {
        if archetype == .heroShot || frameCount <= 1 { return .single }
        // A dump is a handful of frames of one loose thing with no video
        // (`M2PostGeneration` refuses a video-heavy photoDump), which tiles well.
        //
        // This is the shape of the archetype alone, blind to video and dimensions.
        // Anything that can see the frames goes through `available`/`resolve`.
        if archetype == .photoDump, frameCount >= mosaicMinimumFrames { return .mosaic }
        return .carousel
    }

    /// Every shape this frame set may wear, natural shape first. `first` is always
    /// `of(...)`, so nothing changes shape unless asked.
    ///
    ///  * Tiles need `mosaicMinimumFrames`.
    ///  * Tiles never hold clips: a tile shows a poster, `PlaybackController` plays
    ///    one video at a time, and with one use per asset a tiled clip would never
    ///    move anywhere in the feed.
    ///  * Tiles need every frame portrait (`framesTile`).
    ///  * `thenAndNow` is only a carousel: its labels sit on pages 0 and 1.
    ///  * One frame has one shape.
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
        // A dump tiles by nature; other stories tile only when asked.
        if archetype == .photoDump { return [.mosaic, .carousel] }
        return [.carousel, .mosaic]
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

    /// Missing keys default, for the reason at `VisionSignals.init(from:)`: a crop
    /// hint is earned during scoring. `frame` is required, since a hint applied to
    /// the wrong frame is worse than none.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        frame = try container.decode(FrameKind.self, forKey: .frame)
        preferredRect = try container.decodeIfPresent(
            NormalizedRect.self, forKey: .preferredRect
        )
        faceRects = try container.decodeIfPresent(
            [NormalizedRect].self, forKey: .faceRects
        ) ?? []
    }

    public init(
        frame: FrameKind,
        preferredRect: NormalizedRect? = nil,
        faceRects: [NormalizedRect] = []
    ) {
        self.frame = frame
        // Made from the same measurements as `VisionSignals`, and saved beside them.
        self.preferredRect = preferredRect.flatMap { $0.isFinite ? $0 : nil }
        self.faceRects = faceRects.filter(\.isFinite)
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
    /// True when `placeName` was read off the pixels rather than set by the reader.
    /// `PlaceNamer` then leaves `placeName` as it is when a post is re-cut.
    public var placeWasRead: Bool
    /// The named ground this post stood on, when something besides the
    /// distance witnessed it: a stadium, a museum, a theme park. Always a
    /// proper name. See `PlaceNamer`.
    ///
    /// Separate from `placeName`, which is the town around it: the headline
    /// prints the ground, and the town is still a fact about the post.
    public var venueName: String?
    public var labels: [String]
    public var assetCount: Int
    public var anniversaryYears: Int?
    /// Facts a caption can be about beyond month, season and a generic scene label:
    /// faces, clips and their length, night, weekday, holiday.
    public var peopleCount: Int
    public var videoCount: Int
    public var longestVideoSeconds: Double
    public var isAfterDark: Bool
    /// True only when the post is a night post and some frame's local hour is 00-04.
    public var hasFramePastMidnight: Bool
    /// One `year * 100 + month` per member, in the member's caption zone. A month
    /// or year a caption names is checked against every member, not only the
    /// endpoints. Empty on stored payloads that lack it, which fall back to the
    /// endpoint span.
    public var memberLocalYearMonths: [Int]
    public var weekday: String?
    public var holiday: String?
    /// What was known about the day when the post was made. A post without it was made
    /// before anybody asked, and keeps the words it has.
    public var dayWitness: DayWitness?
    /// The pictures from a camera on another zone's clock, which `CameraClocks` put right
    /// before the post was told. Nearly every post has none.
    public var movedClocks: [String: MovedClock]?
    /// The sittings in which old prints were scanned, if the post is made of such pictures.
    public var savedIn: [SavingSession]?
    /// The town a journey ran from and the one it ran to, where no one town is true of it.
    public var route: [String]?

    // MARK: - Facts measured when the post is built

    /// Seconds between the first and last frame. The endpoints' dates alone cannot
    /// tell four minutes from eleven hours.
    public var spanSeconds: Double

    /// How many distinct days of the whole library carry the post's subject, and
    /// how many days the library holds, so a common subject can be told from a rare
    /// one. Days rather than frames, because forty photos of one night are one.
    public var subjectDayCount: Int?
    public var libraryDayCount: Int

    /// Frames in this post the reader favourited.
    public var favouriteCount: Int

    /// The largest face in the post as a fraction of its own frame. A face
    /// filling a third of the picture is a portrait; five small ones across a
    /// wide shot are a scene. `peopleCount` alone cannot separate them.
    public var largestFaceArea: Double

    /// Faces in the frame the post opens on. `peopleCount` is the maximum over all
    /// members, and a claim about who was there is made over the picture it is
    /// drawn on.
    public var leadFaceCount: Int

    /// The most frames this post holds inside any three-minute window — the
    /// shape of someone taking the same picture until they get it.
    public var tightestBurstCount: Int

    /// Seconds of video the feed will actually play: the player trims each clip
    /// (`bestVideoTrim`), unlike `longestVideoSeconds`, the source length.
    public var playedVideoSeconds: Double

    // MARK: - Where this happened, relative to everywhere else
    //
    // See `PlaceIdentity` for why this is a relation rather than a name. Every
    // field is optional or has a "no claim" default: the persisted index has no
    // version field, so a non-optional addition would break existing installs.

    /// Distinct days of the whole library spent at this post's place.
    public var placeVisitDays: Int?

    /// Distinct visits to it, runs of days close enough together to be one going.
    /// "How many times have I been here" counts visits: a five-day trip is one.
    public var placeVisitCount: Int?

    /// Which visit this post sits in, 1-based. `nil` when the post's anchor
    /// day is not one the place holds.
    public var placeVisitOrdinal: Int?

    /// This post happened at the place the reader is at most, so the writer should
    /// not remark on it, except for `placeHomecomingAfterDays`.
    public var placeIsHome: Bool

    /// How far this post's place sits from home. No line is gated on a fixed
    /// distance, which would not generalise.
    public var kilometresFromHome: Double?

    /// Far by this library's own standard: past the 75th percentile of the places
    /// it goes, floored at 100 km. Computed by `PlaceIdentity`, which alone sees
    /// every place.
    public var placeIsFar: Bool

    /// This post is the first time the reader was ever here.
    public var placeFirstVisit: Bool

    /// The reader came back to this place at least once.
    public var placeEverReturned: Bool

    /// Away days immediately before this home day, when it ends a trip. `nil`
    /// otherwise.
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
        placeHomecomingAfterDays: Int? = nil,
        dayWitness: DayWitness? = nil,
        movedClocks: [String: MovedClock]? = nil,
        savedIn: [SavingSession]? = nil,
        route: [String]? = nil
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.season = season
        self.startTimeZoneIdentifier = startTimeZoneIdentifier ?? timeZoneIdentifier
        self.endTimeZoneIdentifier = endTimeZoneIdentifier ?? timeZoneIdentifier
        self.deviceTimeZoneIdentifier = deviceTimeZoneIdentifier
        self.placeName = placeName
        self.placeWasRead = placeWasRead
        self.venueName = venueName
        self.peopleCount = peopleCount
        self.videoCount = videoCount
        self.longestVideoSeconds = longestVideoSeconds
        self.isAfterDark = isAfterDark
        self.hasFramePastMidnight = hasFramePastMidnight
        self.memberLocalYearMonths = memberLocalYearMonths
        self.weekday = weekday
        self.holiday = holiday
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
        self.dayWitness = dayWitness
        self.movedClocks = movedClocks
        self.savedIn = savedIn
        self.route = route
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
        case dayWitness
        case movedClocks
        case savedIn
        case route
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
        // Absent in payloads without it; false means the reader named the place.
        placeWasRead = try container.decodeIfPresent(
            Bool.self, forKey: .placeWasRead
        ) ?? false
        venueName = try container.decodeIfPresent(String.self, forKey: .venueName)
        labels = try container.decode([String].self, forKey: .labels)
        assetCount = try container.decode(Int.self, forKey: .assetCount)
        anniversaryYears = try container.decodeIfPresent(
            Int.self,
            forKey: .anniversaryYears
        )
        // Absent in older payloads; defaults keep them decodable.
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
        // Absent in older payloads. The defaults mean "unknown", and everything built
        // on these fields requires positive evidence.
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
        // Absent in older payloads; `nil`/`false` means no claim. The persisted index
        // has no version field, so none of these may be non-optional without a default.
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
        dayWitness = try container.decodeIfPresent(
            DayWitness.self, forKey: .dayWitness
        )
        movedClocks = try container.decodeIfPresent(
            [String: MovedClock].self, forKey: .movedClocks
        )
        savedIn = try container.decodeIfPresent([SavingSession].self, forKey: .savedIn)
        route = try container.decodeIfPresent([String].self, forKey: .route)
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
        try container.encodeIfPresent(dayWitness, forKey: .dayWitness)
        try container.encodeIfPresent(movedClocks, forKey: .movedClocks)
        try container.encodeIfPresent(savedIn, forKey: .savedIn)
        try container.encodeIfPresent(route, forKey: .route)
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
    /// This is the post's claim to be a telling of these occasions. A bag (a month
    /// of loose ends, a subject catalogue) makes no claim
    /// (`ClusterCandidate.claimsOccasion`), so this is `nil`; when its frames were
    /// shot is in `frameEventIDs`.
    public var eventIDs: [String]?
    /// Capture events the selected media was shot at, whatever the post claims to
    /// be about. The claim decides folding, spacing and re-telling; this decides
    /// whether a hero is redundant and how much novelty a candidate adds. `nil`
    /// means not computed, and readers fall back to `eventIDs`.
    public var frameEventIDs: [String]?
    /// The shape generation asked for, out of `PostLayout.available`, so that two
    /// cuts of one occasion need not look the same. `nil` means the natural shape.
    public var layout: PostLayout?
    /// Whether every selected frame is portrait (`PostLayout.framesTile`), computed
    /// at generation because `drawnLayout` has no asset records. A subset stays
    /// portrait, and `mergeThinMonthTellings`, which grows a post, recomputes it.
    /// `nil` reads as "agrees".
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

    /// The shape this candidate will be drawn in. A requested shape the frames can
    /// no longer wear falls back to the natural one.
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
    /// Which rung these words came from: `place`, or `date-day`, `date-days`,
    /// `date-month`, `date-months`, `date-years`, `date-holiday`. Instruments group
    /// by it (the family column of `replay-diag`). Optional because synthesised
    /// `Codable` does not default a missing key.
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
    public var trackID: String
    public var seed: UInt64
    public var provenance: PostProvenance
    public var cohesionScore: Double
    /// The shape this post is drawn in. Carried on the spec because the ranker may
    /// re-shape a post. Read it through `drawnLayout`, never directly.
    public var layout: PostLayout?
    /// Whether every frame is portrait; see `PostCandidate.tileDimensionsAgree`.
    /// `nil` reads as "agrees", so a stored post's shape does not shift.
    public var tileDimensionsAgree: Bool?

    /// True when the caption names nothing the reader cannot already see, which
    /// selection can read. `nil` means unknown, not `false`.
    public var captionNamesNothing: Bool?

    /// See `PostCopy.family`. `nil` on posts stored without it.
    public var captionFamily: String?

    /// The facts this post's copy was written from, carried so a caption can be
    /// rewritten without re-ranking a feed the reader has already read. Optional:
    /// a non-optional addition would make stored queues undecodable.
    public var captionInputs: CaptionInputs?

    /// The posts this one was made of, as they were before `tellTogether`. A page of
    /// theirs that was full stays a page, and what the reader has met of them comes back
    /// alone. Nil on every other post, and on those stored without it.
    public var madeOf: [PostSpec]?

    public init(
        id: String,
        archetype: PostArchetype,
        orderedAssetIDs: [String],
        cropRects: [String: NormalizedRect],
        videoTrims: [String: VideoTrim] = [:],
        headline: String,
        subhead: String,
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
    /// A streamed pass ranks the whole feed repeatedly while the library is still
    /// being scored, and most of what it ranks is dropped. A record alone therefore
    /// does not spend an occasion (see `prioritizedGenerationClusters`); this flag
    /// does, together with the queue check in
    /// `TellingHistory.deliveredHistory(in:)`.
    public var wasSeen: Bool
    /// When the reader last had it on screen. Nil on a telling they have not
    /// reached, and on one read before the date was kept.
    public var seenAt: Date?

    public init(
        seed: UInt64,
        openingAssetID: String,
        headline: String,
        assetIDs: Set<String>,
        wasSeen: Bool = false,
        seenAt: Date? = nil
    ) {
        self.seed = seed
        self.openingAssetID = openingAssetID
        self.headline = headline
        self.assetIDs = assetIDs
        self.wasSeen = wasSeen
        self.seenAt = seenAt
    }

    // Hand-written so snapshots without the flag still decode. They default to not
    // seen: `deliveredHistory` separately vouches for every telling whose post the
    // queue still carries.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        seed = try container.decode(UInt64.self, forKey: .seed)
        openingAssetID = try container.decode(String.self, forKey: .openingAssetID)
        headline = try container.decode(String.self, forKey: .headline)
        assetIDs = try container.decode(Set<String>.self, forKey: .assetIDs)
        wasSeen = try container.decodeIfPresent(Bool.self, forKey: .wasSeen) ?? false
        seenAt = try container.decodeIfPresent(Date.self, forKey: .seenAt)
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
    /// Posts the reader hid, as opposed to `hiddenAssetIDs`, which condemns the
    /// media. Core needs it so the ranker can fill the slot before selecting. `nil`
    /// reads as none hidden.
    public var hiddenPostIDs: Set<String>?
    /// Which pipeline rules minted the retained queue.
    ///
    /// When it differs from `PipelineRules.epoch`, the rerun retires the whole
    /// queue, the read prefix included, and mints it again: grouping is frozen at
    /// mint, so a queue carried across a rules change keeps the defects the change
    /// removes. Likes, hides, exclusions, `tellingHistory` and signals are kept.
    /// See `ReplayPipeline.run`.
    public var rulesEpoch: Int?
    /// What the reader kept and what they put away, with the posts themselves.
    /// `likedPostIDs`, `hiddenPostIDs` and `hiddenAssetIDs` are the ids the
    /// ranker reads; this is what the reader reads back.
    public var readerChoices: ReaderChoices
    /// When the feed was made anew for somebody who had read most of the one before.
    /// What they read until then belongs to that one.
    public private(set) var readThroughAt: Date?
    /// Pictures without a camera's name that somebody picked by hand and the feed has told.
    /// `nil` for everybody who never gave the app a few pictures only.
    public internal(set) var vouchedAssetIDs: Set<String>?

    mutating func vouch(for assetIDs: some Collection<String>) {
        guard !assetIDs.isEmpty else { return }
        vouchedAssetIDs = (vouchedAssetIDs ?? []).union(assetIDs)
    }

    /// The feed they hold is about to be made anew. Whoever has read most of it would find
    /// the few posts in front that did not get in before, and those never lead. They get
    /// the new feed from its beginning.
    public mutating func startsAgain(at now: Date) {
        let read = VisitOrder.readDates(
            queue: queue, tellingHistory: tellingHistory, since: readThroughAt
        )
        if read.count * 2 > queue.count { readThroughAt = now }
    }

    /// The reader's choices outlive the feed they were made in.
    ///
    /// Every field is read on its own and falls back to its default, so one
    /// undecodable field cannot take the others with it. `queue` changes most often,
    /// while likes, hidden assets and excluded ranges are the reader's own; at
    /// worst the queue is rebuilt from signals. A file that cannot be read at all
    /// is handled by `AppPersistence.load()`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func lenient<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        queue = lenient(.queue, [])
        // Entry by entry, so one bad entry does not cost the rest.
        tellingHistory = container.readable(.tellingHistory)
        likedPostIDs = container.readable(.likedPostIDs)
        hiddenAssetIDs = container.readable(.hiddenAssetIDs)
        excludedDateRanges = container.readable(.excludedDateRanges)
        lastShownPositions = container.readable(.lastShownPositions)
        streamingReveal = (
            try? container.decodeIfPresent(
                StreamingRevealState.self, forKey: .streamingReveal
            )
        ) ?? nil
        hiddenPostIDs = container.contains(.hiddenPostIDs)
            ? container.readable(.hiddenPostIDs) : nil
        rulesEpoch = (
            try? container.decodeIfPresent(Int.self, forKey: .rulesEpoch)
        ) ?? nil
        readerChoices = lenient(.readerChoices, ReaderChoices())
        readThroughAt = lenient(.readThroughAt, nil)
        vouchedAssetIDs = container.contains(.vouchedAssetIDs)
            ? container.readable(.vouchedAssetIDs) : nil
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
        rulesEpoch: Int? = nil,
        readerChoices: ReaderChoices = ReaderChoices()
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
        self.readerChoices = readerChoices
    }

    /// The fields the pipeline owns, carried onto the reader's state.
    ///
    /// A rerun's output holds stale copies of everything the reader may have changed
    /// while it ran, so the App never assigns `output.state` whole. The list lives
    /// here, with a test, so that a new minted field (`rulesEpoch`, say, without
    /// which every queue is retired on every pass) is not forgotten.
    ///
    /// - Parameter reading: the post on screen. Nothing joins it while somebody looks at it.
    public func carryingPipelineResult(
        _ minted: FeedState, reading: String? = nil
    ) -> FeedState {
        var carried = self
        carried.queue = minted.queue
        if let now = queue.first(where: { $0.id == reading }),
           let place = carried.queue.firstIndex(where: { $0.id == reading }),
           Set(carried.queue[place].orderedAssetIDs).isStrictSuperset(of: now.orderedAssetIDs) {
            // What had joined it is in no other post, and follows it.
            carried.queue.replaceSubrange(place...place, with: [now]
                + StreamingRevealPolicy.left(of: carried.queue[place], beside: [now]))
        }
        carried.tellingHistory = minted.tellingHistory
        // History is written by both sides, so a page turned while the pass ran keeps
        // its mark.
        for (key, records) in tellingHistory {
            for record in records where record.wasSeen {
                carried.markSeen(record, under: key)
            }
        }
        carried.lastShownPositions = minted.lastShownPositions
        carried.rulesEpoch = minted.rulesEpoch
        carried.vouchedAssetIDs = minted.vouchedAssetIDs
        return carried
    }

    private mutating func markSeen(_ record: TellingRecord, under key: String) {
        guard let index = tellingHistory[key]?.firstIndex(where: {
            $0.seed == record.seed && $0.openingAssetID == record.openingAssetID
        }) else {
            tellingHistory[key, default: []].append(record)
            return
        }
        tellingHistory[key]?[index].wasSeen = true
        tellingHistory[key]?[index].assetIDs = record.assetIDs
        if let seenAt = record.seenAt {
            tellingHistory[key]?[index].seenAt = seenAt
        }
    }
}

// MARK: - Music and ranking

public struct MusicTrack: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var filename: String
    /// What the song is called, as the feed and the credits show it.
    public var title: String?
    /// The recording artist. Optional because some manifests lack it; the sequence
    /// planner uses it to keep neighbouring posts off the same artist.
    public var artist: String?
    public var moodTags: [String]
    public var bpm: Int
    public var energy: Double
    public var valence: Double
    /// 0 cold and electronic, 1 warm and played by hand. Read from the tags where
    /// a manifest does not say.
    public var warmth: Double?
    /// 0 broad daylight, 1 the middle of the night. Read from the tags as well.
    public var night: Double?
    public var loopable: Bool
    public var license: String
    public var attribution: String?

    public init(
        id: String,
        filename: String,
        title: String? = nil,
        artist: String? = nil,
        moodTags: [String],
        bpm: Int,
        energy: Double,
        valence: Double,
        warmth: Double? = nil,
        night: Double? = nil,
        loopable: Bool,
        license: String,
        attribution: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.title = title
        self.artist = artist
        self.moodTags = moodTags
        self.bpm = bpm
        self.energy = energy
        self.valence = valence
        self.warmth = warmth
        self.night = night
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
