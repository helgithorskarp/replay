import Foundation

/// Who smiles in a picture, who laughs, whose eyes are shut and who has turned
/// away: counts over the faces it is of (`FaceQuality.besideTheLargest`).
///
/// `FaceQuality` cannot say this. It likes a face held still, so a laugh scores
/// below a blank look. Neither may judge a picture: a sleeping baby and two
/// people lost in each other are lovely. Both only choose between takes of one
/// moment.
///
/// Of 160 faces looked at, one of 50 clear smiles went unseen and 14 of 83 faces
/// without one were called a smile. Every pair of takes that this told apart was
/// told apart rightly or did not matter.
public struct FaceExpression: Codable, Hashable, Sendable {
    /// Zero when nobody could say: the picture was asked about, and is not asked again.
    public var faces: Int
    public var smiling: Int
    public var laughing: Int
    /// Eyes shut without a smile. Many people laugh with their eyes shut.
    public var shut: Int
    public var away: Int

    public init(faces: Int, smiling: Int = 0, laughing: Int = 0, shut: Int = 0, away: Int = 0) {
        self.faces = faces
        self.smiling = smiling
        self.laughing = laughing
        self.shut = shut
        self.away = away
    }

    /// One face as it was measured.
    public struct Face: Sendable {
        let box: NormalizedRect
        let smiles: Bool?
        let isShut: Bool
        let mouthOpen: Double
        let turned: Double

        /// - Parameter smiles: nil when nobody could say.
        /// - Parameter mouthOpen: height of the opening between the lips by its width.
        /// - Parameter turned: how far to the side the head is, in radians.
        public init(
            box: NormalizedRect, smiles: Bool?, isShut: Bool, mouthOpen: Double, turned: Double
        ) {
            self.box = box
            self.smiles = smiles
            self.isShut = isShut
            self.mouthOpen = mouthOpen
            self.turned = turned
        }
    }

    /// A smile with the mouth this far open is a laugh. All seven of those looked
    /// at were, and below it a talking mouth begins.
    static let laugh = 0.75
    /// Nearly thirty degrees. Below it somebody still looks this way.
    static let turnedAway = 0.5

    public static func of(_ faces: [Face]) -> FaceExpression {
        func area(_ face: Face) -> Double { face.box.width * face.box.height }
        let largest = faces.map(area).max() ?? 0
        guard largest >= FaceQuality.visible else { return FaceExpression(faces: 0) }
        let main = faces.filter { area($0) >= largest * FaceQuality.besideTheLargest }
        guard main.allSatisfy({ $0.smiles != nil }) else { return FaceExpression(faces: 0) }
        return FaceExpression(
            faces: main.count,
            smiling: main.count { $0.smiles == true },
            laughing: main.count { $0.smiles == true && $0.mouthOpen >= laugh },
            shut: main.count { $0.smiles == false && $0.isShut },
            away: main.count { abs($0.turned) >= turnedAway }
        )
    }

    /// The same faces, and somebody more smiles, laughs or has their eyes open,
    /// while nobody does less. Where somebody else turns away for it, only a laugh
    /// is worth that.
    public func isHappier(than other: FaceExpression) -> Bool {
        isComparable(to: other)
            && smiling >= other.smiling && laughing >= other.laughing && shut <= other.shut
            && (laughing > other.laughing
                || away <= other.away && (smiling > other.smiling || shut < other.shut))
    }

    /// Whether knowing this of another take could put it in the place of that one.
    public func maySpeak(against shown: FaceExpression) -> Bool {
        isHappier(than: shown) || isComparable(to: shown) && away < shown.away
    }

    /// Whether nobody came out worse than in that one, so that the page may decide
    /// between the two. A laugh is worth more than any page, and a head that is turned
    /// away costs what a smile gives.
    func isAsHappy(as other: FaceExpression) -> Bool {
        isComparable(to: other) && laughing >= other.laughing && shut <= other.shut
            && balance >= other.balance
    }

    var balance: Int { mood - away }

    func isComparable(to other: FaceExpression) -> Bool {
        faces > 0 && faces == other.faces
    }

    /// For the best of several takes that are all happier than the one shown.
    var mood: Int { smiling + laughing - shut }
}
