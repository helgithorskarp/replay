import ReplayCore
import SwiftUI

/// The photograph itself where it has its page to itself and settles: drawn a little larger
/// while the page arrives, it comes to rest once the reader has.
struct StillMoment: UIViewRepresentable {
    let assetID: String
    let image: UIImage
    let motion: StillMotion
    let touch: StillMomentView.Touch
    /// How far the page has closed into its light on the earth, if it was asked to.
    let earth: PlaceVisit.Stage?
    /// Whether its page is the one in front of the reader.
    @Binding var isInFront: Bool
    let model: AppModel

    func makeUIView(context: Context) -> StillMomentView {
        let view = StillMomentView(assetID: assetID, model: model)
        view.motion = view.stage.settled.contains(assetID) ? nil : motion
        view.addSubview(view.picture)
        return view
    }

    func updateUIView(_ view: StillMomentView, context: Context) {
        view.picture.image = image
        view.earth = earth
        view.tell = { [$isInFront] in $isInFront.wrappedValue = $0 }
        view.touch = touch
    }

    static func dismantleUIView(_ view: StillMomentView, coordinator: ()) {
        view.stage.remove(view)
    }
}

extension LiveStage {
    /// The clips and the Live Photos start by themselves, and the phone has power to spare.
    var stillsMove: Bool {
        startsByItself() && !UIAccessibility.isVoiceOverRunning
            && !PhoneState.isHot && !PhoneState.isSavingPower
    }
}

extension AppModel {
    /// A picture as the page that is seen draws it at rest: a panorama may stand high there.
    func asItStands(_ picture: PagePicture) -> PagePicture {
        guard picture.tall != nil else { return picture }
        let stage = photoLibrary.liveStage
        // Before there is a page the same is asked that the page will ask.
        let isTall = stage.standsTall(picture.assetID) ?? (
            stage.stillsMove && assetRecord(for: picture.assetID)?.mediaType != .livePhoto
                && !UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory
        )
        return isTall ? picture.standingTall : picture
    }

    /// The same as it is drawn just now, wherever its glide has come to.
    func asItIsDrawn(_ picture: PagePicture) -> PagePicture {
        let rest = asItStands(picture)
        guard rest != picture,
              let view = photoLibrary.liveStage.view(of: picture.assetID) as? StillMomentView
        else { return rest }
        let crop = rest.crop
        return PagePicture(
            assetID: rest.assetID, x: rest.x, y: rest.y, width: rest.width, height: rest.height,
            crop: NormalizedRect(
                x: crop.x - view.away, y: crop.y, width: crop.width, height: crop.height
            )
        )
    }
}

/// Its moment is the way to rest. The system draws that, and nothing is left of it afterwards.
final class StillMomentView: LiveMomentView {
    enum Touch { case none, held, pinched }

    let picture = UIImageView()
    /// Nil from the moment it begins.
    fileprivate(set) var motion: StillMotion?
    /// A hold brings it to rest while the page opens. Two fingers keep it where they met it.
    /// A photograph that comes when the finger is there already lies at rest from the start.
    var touch = Touch.none {
        didSet {
            guard touch != oldValue else { return }
            guard stage.front === self else { return setNeedsLayout() }
            touch == .pinched ? stop() : settle()
        }
    }

    /// The circle that closes is aimed at what is seen, so a panorama lies still for it. When
    /// the circle turns round, the rest of the way follows.
    override var earth: PlaceVisit.Stage? {
        didSet {
            guard earth != oldValue, motion == nil, away != 0 else { return }
            if earth == .closing { stop() } else if earth == nil { settle() }
        }
    }

    /// How far a panorama is from rest just now, as a share of its width.
    var away: Double {
        let now = (picture.layer.presentation() ?? picture.layer).affineTransform()
        return now.a == 1 && bounds.width > 0 ? now.tx / bounds.width : 0
    }

    var tell: (Bool) -> Void = { _ in }

    // Outside the update that takes the page away.
    override func arrive() {
        super.arrive()
        Task { tell(true) }
    }

    override func leave() {
        super.leave()
        Task { tell(false) }
    }

    /// While a hold closes a panorama that glides: how wide it was drawn, and how far from
    /// rest it was, as a share of that.
    private var closing: (width: CGFloat, left: CGFloat)?

    private var isSettling: Bool { picture.layer.animation(forKey: "settle") != nil }
    override var isGoing: Bool { isSettling && isScrolled && isOnTheGlass }

    override func layoutSubviews() {
        super.layoutSubviews()
        UIView.performWithoutAnimation {
            picture.bounds = bounds
            picture.center = CGPoint(x: bounds.midX, y: bounds.midY)
            if let motion {
                picture.transform = touch == .none ? place(motion.stands[0]) : .identity
            }
            // By how far it has closed and not by a clock, or the page is bare beside it.
            if let closing, let glass = window?.bounds.width, closing.width > glass {
                let isLeft = min(1, max(0, (bounds.width - glass) / (closing.width - glass)))
                picture.anchorPoint.x = 0.5 - closing.left * isLeft
            }
        }
    }

    private func place(_ stand: StillMotion.Stand) -> CGAffineTransform {
        CGAffineTransform(
            a: stand.scale, b: 0, c: 0, d: stand.scale,
            tx: stand.x * bounds.width, ty: stand.y * bounds.height
        )
    }

    override func play() async {
        guard !Task.isCancelled, touch == .none, let motion else { return }
        stop()
        picture.transform = .identity
        let move = CAKeyframeAnimation(keyPath: "transform")
        move.values = motion.stands.map { CATransform3DMakeAffineTransform(place($0)) }
        move.keyTimes = motion.times.map { $0 as NSNumber }
        // Begins softly, and nobody sees when it is over.
        move.timingFunctions = motion.times.dropFirst().map { _ in
            CAMediaTimingFunction(controlPoints: 0.35, 0, motion.times.count > 2 ? 0.45 : 0.2, 1)
        }
        move.duration = motion.seconds
        // By itself it begins some milliseconds later, and a touch before that would find the
        // photograph at the end of its way.
        move.beginTime = picture.layer.convertTime(CACurrentMediaTime(), from: nil)
        move.fillMode = .backwards
        picture.layer.add(move, forKey: "settle")
    }

    /// Where it is just now, and it has had its moment.
    private func stop() {
        motion = nil
        stage.settled.insert(assetID)
        guard isSettling, let now = picture.layer.presentation()?.affineTransform() else { return }
        picture.layer.removeAnimation(forKey: "settle")
        picture.transform = now
    }

    override func settle() {
        super.settle()
        stop()
        // A hold makes the whole picture smaller meanwhile. So the way that is left is a
        // share of it and no longer points.
        let left = picture.transform
        picture.transform = CGAffineTransform(scaleX: left.a, y: left.d)
        picture.anchorPoint.x -= left.tx / max(1, left.a * bounds.width)
        picture.anchorPoint.y -= left.ty / max(1, left.d * bounds.height)
        closing = touch == .held && left.a == 1 && left.tx != 0
            ? (bounds.width, 0.5 - picture.anchorPoint.x) : nil
        guard closing == nil else { return }
        UIView.animate(ReplayStyle.open) { [picture] in
            picture.transform = .identity
            picture.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        }
    }

    override func letGo() {
        super.letGo()
        guard motion == nil else { return }
        closing = nil
        picture.layer.removeAllAnimations()
        picture.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        picture.transform = .identity
    }
}
