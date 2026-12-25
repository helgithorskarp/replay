import Foundation

/// A photograph or a clip as the page engine sees it.
public struct TemplateFrame: Hashable, Sendable {
    /// width / height of the file.
    public var aspect: Double
    /// The faces the scan found, as fractions of the upright picture, origin
    /// top-left. Known for the whole library, long before `framing` is.
    public var faces: [NormalizedRect]
    /// Mean colour in linear light, three channels.
    public var meanLinearRGB: [Double]?
    /// What a crop may not lose. `nil` until the photograph is about to be
    /// shown, and it is drawn whole until then.
    public var framing: PhotoFraming?
    public var isVideo: Bool
    /// Width of the file in pixels, when known.
    public var pixelWidth: Int?
    /// How good it looks by itself, 0...1.
    public var looks: Double

    /// Which of several pictures on a page is drawn largest.
    var leads: Double { looks + (faces.isEmpty ? 0 : 0.2) }

    public init(
        aspect: Double,
        faces: [NormalizedRect] = [],
        meanLinearRGB: [Double]? = nil,
        framing: PhotoFraming? = nil,
        isVideo: Bool = false,
        pixelWidth: Int? = nil,
        looks: Double = 0
    ) {
        self.aspect = max(.leastNonzeroMagnitude, aspect)
        self.faces = faces
        self.meanLinearRGB = meanLinearRGB
        self.framing = framing
        self.isVideo = isVideo
        self.pixelWidth = pixelWidth
        self.looks = looks
    }

    /// A photograph as the library knows it. The one place that puts a frame
    /// together, so that the ranking, the phone and the Mac tools plan the
    /// same pages.
    public init(record: AssetRecord, signals: VisionSignals?) {
        let isVideo = record.mediaType == .video
        // A clip moves: a face of any moment the scan looked at counts.
        let found = (signals?.faceRects ?? [])
            + (isVideo ? (signals?.videoFrames ?? []).flatMap(\.faceRects) : [])
        self.init(
            aspect: Double(max(1, record.pixelWidth)) / Double(max(1, record.pixelHeight)),
            faces: found.filter {
                $0.x.isFinite && $0.y.isFinite && $0.width.isFinite && $0.height.isFinite
            }.map(TemplateFrame.upright),
            meanLinearRGB: signals?.meanLinearRGB,
            framing: signals?.framing,
            isVideo: isVideo,
            pixelWidth: record.pixelWidth,
            looks: signals?.aestheticScore ?? 0
        )
    }

    /// Vision's boxes have their origin at the bottom left. This is the one
    /// place that turns them over.
    static func upright(_ rect: NormalizedRect) -> NormalizedRect {
        NormalizedRect(
            x: rect.x, y: 1 - (rect.y + rect.height),
            width: rect.width, height: rect.height
        )
    }

    /// The same photograph before anything in it was measured.
    var unmeasured: TemplateFrame {
        var frame = self
        frame.framing = nil
        return frame
    }
}
