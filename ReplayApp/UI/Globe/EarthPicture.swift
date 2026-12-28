import SwiftUI

/// The last page of the feed as a picture to send, in the shape of a story:
/// the lit earth, whose life it is not said, and how much of it there is.
struct EarthPicture: View {
    struct Words: Equatable {
        /// "52 posts"
        let posts: String
        let places: Int
        /// "1,850 photos and videos since 2019"
        let photographs: String

        /// One or two places are no number worth saying.
        var lines: [String] {
            [places < 3 ? posts : "\(posts) from \(places.formatted()) places", photographs]
        }
    }

    /// The words over the numbers, and over the picture in the share sheet.
    static let title = "Your life, so far"

    /// In points, and three pixels to each.
    static let size = CGSize(width: 360, height: 640)
    nonisolated static let scale: CGFloat = 3
    /// Larger than on the page, and with its middle where a page has it.
    private static let stage = CGSize(width: 360, height: 584)
    private static let middle: CGFloat = 256

    let earth: CGImage
    let words: Words

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            Image(decorative: earth, scale: Self.scale)
                .position(x: Self.size.width / 2, y: Self.middle)
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.title)
                    .font(.system(size: 30, weight: .bold))
                    .tracking(ReplayStyle.titleTracking)
                    .foregroundStyle(ReplayStyle.ink)
                    .padding(.bottom, 8)
                ForEach(words.lines, id: \.self) { line in
                    Text(line)
                        .font(.system(size: 15))
                        .lineSpacing(3)
                        .foregroundStyle(ReplayStyle.secondInk)
                }
                HStack(spacing: 8) {
                    IconHalves()
                    Text(Wordmark.name)
                        .font(ReplayStyle.wordmark)
                        .tracking(ReplayStyle.wordmarkTracking)
                        .foregroundStyle(ReplayStyle.ink)
                }
                .padding(.top, 26)
            }
            .padding(.leading, 26)
            .padding(.bottom, 40)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .environment(\.colorScheme, .dark)
    }

    /// Exactly 1080 by 1920.
    @MainActor
    static func draw(_ survey: LibrarySurvey, words: Words) async -> CGImage? {
        let globe = GlobeModel()
        globe.show(survey)
        if survey.places.isEmpty { globe.faceTheReader() } else {
            globe.faceTheLights(atOnce: true)
        }
        let pixels = CGSize(width: stage.width * scale, height: stage.height * scale)
        let view = globe.modelView
        let lens = globe.projectionMatrix(aspect: Float(pixels.width / pixels.height))
        let distance = Float(globe.distance)
        let earth = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            var lights = GlobeLights(survey.lights)
            lights.showAll()
            return GlobePainter.shared?.picture(
                of: GlobeMoment(
                    modelView: view, projection: lens, distance: distance,
                    lights: lights.drawn
                ),
                size: pixels, scale: scale
            )
        }.value
        guard let earth else { return nil }
        let renderer = ImageRenderer(content: EarthPicture(earth: earth, words: words))
        renderer.scale = scale
        renderer.isOpaque = true
        return renderer.cgImage
    }
}

/// The icon without its ground: two cream halves of a circle, the left one a third
/// of the width lower than the right.
struct IconHalves: View {
    /// Of the circle. The two halves are a third higher than that.
    var width: CGFloat = 15

    var body: some View {
        ZStack(alignment: .topLeading) {
            Half(isLeft: true, width: width).offset(y: width / 3)
            Half(isLeft: false, width: width).offset(x: width / 2)
        }
        .frame(width: width, height: width * 4 / 3, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private struct Half: View {
        let isLeft: Bool
        let width: CGFloat

        var body: some View {
            UnevenRoundedRectangle(
                topLeadingRadius: isLeft ? width / 2 : 0,
                bottomLeadingRadius: isLeft ? width / 2 : 0,
                bottomTrailingRadius: isLeft ? 0 : width / 2,
                topTrailingRadius: isLeft ? 0 : width / 2,
                style: .circular
            )
            .fill(LinearGradient(
                colors: [
                    Color(red: 1, green: 0.980, blue: 0.941),
                    Color(red: 1, green: 0.937, blue: 0.839),
                    Color(red: 1, green: 0.860, blue: 0.690),
                ],
                startPoint: .top, endPoint: .bottom
            ))
            .frame(width: width / 2, height: width)
        }
    }
}

/// The same two halves as one outline, for one plain colour.
struct IconOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.width / 2
        var path = Path()
        for (start, top) in [(-90.0, 0), (90, rect.width / 3)] {
            path.addArc(
                center: CGPoint(x: rect.midX, y: rect.minY + top + radius), radius: radius,
                startAngle: .degrees(start), endAngle: .degrees(start + 180), clockwise: false
            )
        }
        path.closeSubpath()
        return path
    }
}
