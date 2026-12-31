import ReplayCore
import SwiftUI

/// How a page is drawn while the circle it is seen through is small: smaller, with
/// the face of its picture in the middle of the circle.
///
/// It depends on nothing but how large the circle is, so opening, closing and
/// turning round half way are the same movement. A circle of radius r shows the part
/// of the picture around one point as far as one reach. Both go from the face to where
/// the page is in the end, and come to rest without a jerk as the circle touches the
/// nearest edge of the picture. Any later, and a circle that large would show what is
/// not there.
struct CloseUp: Equatable {
    let picture: CGRect
    /// The middle of the head, and how far it reaches, on the page.
    let head: CGPoint
    let reach: CGFloat
    /// The middle of the circle, and the circle from which on the page stands still.
    let centre: CGPoint
    let rest: CGFloat

    /// - Parameter picture: the part of the page that has the picture on it.
    init?(on head: CGRect, in picture: CGRect, centre: CGPoint) {
        self.picture = picture
        rest = min(
            centre.x - picture.minX, picture.maxX - centre.x,
            centre.y - picture.minY, picture.maxY - centre.y
        )
        guard rest > 60 else { return nil }
        self.head = CGPoint(x: head.midX, y: head.midY)
        self.reach = min(rest, max(head.width, head.height) / 2)
        self.centre = centre
    }

    /// What of the page a circle of this radius shows.
    func seen(at radius: CGFloat) -> (middle: CGPoint, reach: CGFloat) {
        let part = min(1, radius / rest)
        let shown = radius + reach * pow(1 - part, 1.3)
        // A small circle stays on the face.
        let left = 1 - part * part * (3 - 2 * part)
        func inside(_ middle: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            part < 1 ? min(max(middle, low + shown), high - shown) : middle
        }
        return (
            CGPoint(
                x: inside(centre.x + (head.x - centre.x) * left, picture.minX, picture.maxX),
                y: inside(centre.y + (head.y - centre.y) * left, picture.minY, picture.maxY)
            ),
            shown
        )
    }

    /// The same for a layer of this size, which is moved from its middle.
    func transform(at radius: CGFloat, in size: CGSize) -> CATransform3D {
        let seen = seen(at: radius), scale = radius / seen.reach
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        return CATransform3DScale(
            CATransform3DMakeTranslation(
                centre.x - middle.x + scale * (middle.x - seen.middle.x),
                centre.y - middle.y + scale * (middle.y - seen.middle.y), 0
            ),
            scale, scale, 1
        )
    }
}

extension AppModel {
    /// Around the largest face on a page, or around what draws the eye.
    func closeUp(of page: PlannedPage, on glass: PageSize) -> CloseUp? {
        // The photographs of the wait stand still, and a panorama among them is the strip.
        // Of the pages of the feed only the first is asked for before the wait is over.
        let isOfTheFeed = !isWaiting || phase != .indexing
            && page == posts.first.flatMap { plannedPages(for: $0).first }
        let pictures = page.pictures(on: glass).map { isOfTheFeed ? asItIsDrawn($0) : $0 }
        let middle = CGPoint(
            x: glass.width * GlobeStage.centre.x, y: glass.height * GlobeStage.centre.y
        )
        let whole = pictures.count == 1
            ? pictures[0].box : CGRect(x: 0, y: 0, width: glass.width, height: glass.height)
        let framings = pictures.map { visionSignals[$0.assetID]?.framing }
        let faces: [CGRect] = pictures.indices.flatMap { index in
            (framings[index]?.faces ?? []).compactMap(pictures[index].shows)
        }
        if let face = faces.max(by: { $0.width * $0.height < $1.width * $1.height }) {
            // The box ends at the brow and the chin.
            return CloseUp(
                on: face.insetBy(dx: -0.35 * face.width, dy: -0.35 * face.height),
                in: whole, centre: middle
            )
        }
        guard let first = pictures.first else { return nil }
        let eye = framings[0].flatMap(first.eye) ?? CGPoint(x: first.box.midX, y: first.box.midY)
        let reach = min(first.box.width, first.box.height) * 0.4
        return CloseUp(
            on: CGRect(x: eye.x, y: eye.y, width: 0, height: 0).insetBy(dx: -reach, dy: -reach),
            in: whole, centre: middle
        )
    }
}

private extension PagePicture {
    var box: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// Where a part of the picture stands on the page, if its middle is seen at all.
    func shows(_ part: NormalizedRect) -> CGRect? {
        let rect = CGRect(
            x: x + (part.x - crop.x) * drawnWidth, y: y + (part.y - crop.y) * drawnHeight,
            width: part.width * drawnWidth, height: part.height * drawnHeight
        )
        return box.contains(CGPoint(x: rect.midX, y: rect.midY)) ? rect : nil
    }

    /// The middle of where people look in the part that is seen.
    func eye(_ framing: PhotoFraming) -> CGPoint? {
        func middle(_ profile: [UInt8], from: Double, length: Double) -> Double? {
            var sum = 0.0, weight = 0.0
            for (bin, pull) in profile.enumerated() {
                let at = (Double(bin) + 0.5) / Double(profile.count)
                guard at > from, at < from + length else { continue }
                sum += at * Double(pull)
                weight += Double(pull)
            }
            return weight > 0 ? (sum / weight - from) / length : nil
        }
        guard let across = middle(framing.attentionColumns, from: crop.x, length: crop.width),
              let down = middle(framing.attentionRows, from: crop.y, length: crop.height)
        else { return nil }
        return CGPoint(x: x + across * width, y: y + down * height)
    }
}
