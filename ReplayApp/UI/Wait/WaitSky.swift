import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// One photograph, placed in the sky.
///
/// The position carries meaning: `x` is where the frame sits in the library's
/// timeline and `y` its time of day, so the same roll always draws the same sky.
struct SkyStar {
    let id: String
    let x: CGFloat
    let y: CGFloat
    let radius: CGFloat
    let alpha: Double
    /// 0 = the far plane (small, faint, drifts least). 1 = the near plane.
    let plane: Int
    /// Vision has looked at this photograph.
    var lit: Bool = false
}

struct SkyPlanes {
    var far: [SkyStar] = []
    var near: [SkyStar] = []
}

struct SkyField {
    var stars: [SkyStar] = []
    var first: Date?
    var last: Date?
    /// The true roll size, which is what gets printed. `stars` may be an
    /// even sample of it — see `Sky.maxPoints`.
    var total = 0
    var hasPhotos = false
    var hasVideos = false
    var origin: Double = 0
    var span: Double = 1
}

enum Sky {
    /// The most points drawn. A larger roll is sampled evenly across time, so the
    /// shape of its distribution survives. The printed count is always the true one.
    static let maxPoints = 900
    /// How much of the screen's height the sky occupies. The rest belongs
    /// to the readout and the horizon.
    static let band = GlobeStage.band

    /// A stable hash, so that re-rendering never reshuffles the stars.
    static func fraction(_ id: String, salt: UInt64) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 ^ salt
        for byte in id.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        return Double(hash % 10_000) / 10_000
    }

    static func build(from records: [AssetRecord]) -> SkyField {
        var field = SkyField()
        guard !records.isEmpty else { return field }
        let sorted = records.sorted { $0.creationDate < $1.creationDate }
        field.total = sorted.count
        field.hasPhotos = sorted.contains { $0.mediaType != .video }
        field.hasVideos = sorted.contains { $0.mediaType == .video }
        field.first = sorted.first?.creationDate
        field.last = sorted.last?.creationDate
        field.origin = sorted[0].creationDate.timeIntervalSinceReferenceDate
        field.span = max(
            sorted[sorted.count - 1].creationDate.timeIntervalSinceReferenceDate
                - field.origin,
            1
        )

        let step = max(1, sorted.count / maxPoints)
        var stars: [SkyStar] = []
        stars.reserveCapacity(min(sorted.count, maxPoints) + 1)
        var index = 0
        while index < sorted.count {
            stars.append(star(for: sorted[index], in: field))
            index += step
        }
        field.stars = stars
        return field
    }

    /// `x` is the date across the library's whole span. `y` is the time of day, in
    /// the zone the photograph was taken, running from 4am at the top to 4am at the
    /// bottom. The frames of one occasion are therefore neighbours on both axes.
    static func star(for record: AssetRecord, in field: SkyField) -> SkyStar {
        let time =
            (record.creationDate.timeIntervalSinceReferenceDate - field.origin)
            / field.span
        // A hair of jitter on each axis, so a burst shot inside one minute
        // reads as a tight knot of light rather than one overdrawn dot.
        let jitter = (fraction(record.stableID, salt: 7) - 0.5) * 0.012
        let grade = fraction(record.stableID, salt: 41)
        let plane = grade > 0.74 ? 1 : 0

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone =
            record.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        let parts = calendar.dateComponents([.hour, .minute], from: record.creationDate)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        // 04:00 sits at the top; the day runs down the screen.
        let dayFraction = (hour - 4 + 24).truncatingRemainder(dividingBy: 24) / 24
        let settle = (fraction(record.stableID, salt: 19) - 0.5) * 0.03

        return SkyStar(
            id: record.stableID,
            x: CGFloat(min(max(time + jitter, 0), 1)),
            y: 0.055 + 0.9 * CGFloat(min(max(dayFraction + settle, 0), 1)),
            radius: plane == 1
                ? 1.45 + CGFloat(grade - 0.74) * 2.2
                : 0.7 + CGFloat(grade) * 0.75,
            alpha: plane == 1 ? 0.46 + grade * 0.2 : 0.2 + grade * 0.2,
            plane: plane
        )
    }

    static func split(_ stars: [SkyStar]) -> SkyPlanes {
        SkyPlanes(
            far: stars.filter { $0.plane == 0 },
            near: stars.filter { $0.plane == 1 }
        )
    }

    /// Where a moment sits on the screen's time axis.
    static func position(of date: Date, in field: SkyField) -> CGFloat {
        let time =
            (date.timeIntervalSinceReferenceDate - field.origin) / field.span
        return CGFloat(min(max(time, 0), 1))
    }
}

/// Two `Canvas` planes drifting at different rates over a turning sky. All the
/// motion is transforms and opacity on rasterized layers, so it stays smooth
/// while Vision uses the GPU.
struct ConstellationSky: View {
    let planes: SkyPlanes
    let generation: Int
    let still: Bool

    @State private var driftFar = false
    @State private var driftNear = false
    @State private var turn = false
    @State private var breatheFar = false
    @State private var breatheNear = false

    var body: some View {
        ZStack {
            StarLayer(generation: generation, stars: planes.far)
                .equatable()
                .offset(x: driftFar ? 4 : -4, y: driftFar ? -2.5 : 2.5)
                .opacity(breatheFar ? 0.78 : 1)

            StarLayer(generation: generation, stars: planes.near)
                .equatable()
                .offset(x: driftNear ? -11 : 11, y: driftNear ? 6 : -6)
                .opacity(breatheNear ? 1 : 0.84)
        }
        .rotationEffect(.degrees(turn ? 0.75 : -0.75))
        .allowsHitTesting(false)
        .task {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 41).repeatForever(autoreverses: true)) {
                driftFar = true
            }
            withAnimation(.easeInOut(duration: 29).repeatForever(autoreverses: true)) {
                driftNear = true
            }
            withAnimation(.linear(duration: 130).repeatForever(autoreverses: true)) {
                turn = true
            }
            withAnimation(.easeInOut(duration: 5.3).repeatForever(autoreverses: true)) {
                breatheFar = true
            }
            withAnimation(.easeInOut(duration: 7.9).repeatForever(autoreverses: true)) {
                breatheNear = true
            }
        }
    }
}

/// One plane of the sky.
///
/// `Equatable` on an integer generation keeps this `Canvas` from redrawing on
/// every model tick while the scoring pass needs the GPU.
struct StarLayer: View, Equatable {
    let generation: Int
    let stars: [SkyStar]

    nonisolated static func == (lhs: StarLayer, rhs: StarLayer) -> Bool {
        lhs.generation == rhs.generation
    }

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            for star in stars {
                let centre = CGPoint(x: star.x * size.width, y: star.y * size.height)
                if star.lit {
                    // The halo is a radial gradient: a blur would cost an offscreen pass
                    // per redraw, and a flat disc reads as a grey ring with a hard edge.
                    let halo = star.radius * 6.4
                    context.fill(
                        Path(
                            ellipseIn: CGRect(
                                x: centre.x - halo,
                                y: centre.y - halo,
                                width: halo * 2,
                                height: halo * 2
                            )
                        ),
                        with: .radialGradient(
                            Gradient(stops: [
                                .init(color: .white.opacity(0.32), location: 0),
                                .init(color: .white.opacity(0.09), location: 0.32),
                                .init(color: .white.opacity(0), location: 1),
                            ]),
                            center: centre,
                            startRadius: 0,
                            endRadius: halo
                        )
                    )
                }
                let radius = star.lit ? star.radius * 1.3 : star.radius
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: centre.x - radius,
                            y: centre.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                    ),
                    with: .color(
                        .white.opacity(star.lit ? min(0.98, star.alpha + 0.45) : star.alpha)
                    )
                )
            }
        }
        .allowsHitTesting(false)
    }
}

/// The line a story makes: its frames, joined in the order they were taken,
/// traced on rather than faded in. One `Path` of at most twelve points with
/// an animated `trim` — the whole beat costs a stroked polyline.
struct ConstellationFigure: View {
    let points: [CGPoint]
    let drawn: Bool

    var body: some View {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
        }
        .trim(from: 0, to: drawn ? 1 : 0)
        .stroke(
            .white.opacity(0.42),
            style: StrokeStyle(lineWidth: 0.8, lineCap: .round, lineJoin: .round)
        )
        .animation(.easeInOut(duration: 1.15), value: drawn)
        .allowsHitTesting(false)
    }
}
