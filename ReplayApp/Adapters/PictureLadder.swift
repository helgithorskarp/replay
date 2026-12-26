import CoreGraphics
import Foundation
import os

/// The ways to ask for a photograph's pixels, in the order they are tried.
///
/// With "Optimize iPhone Storage" most originals are only in iCloud, and what the
/// phone keeps in their place is handed out differently from one iOS to the next:
/// on iOS 26 `thumb` brought nearly all of them, on iOS 27 none. So every way is
/// tried, and the trace says which ones brought something (`PictureWays`).
enum PictureWay: String, CaseIterable, Sendable {
    /// As good as it was asked for, out of what is on the phone.
    case local = "fetch.local"
    /// Whatever the phone has of it, however many answers that takes.
    case preview = "fetch.preview"
    /// Whatever the phone has at hand, in one answer.
    case thumb = "fetch.thumb"
    /// A small one, which can come out of another store.
    case small = "fetch.small"
    /// As small as in the grid of Photos, taken as large as it is kept.
    case grid = "fetch.grid"
    /// Out of the reader's own iCloud.
    case network = "fetch.network"

    /// The longer side to ask for, of a picture wanted this large.
    func side(of wanted: CGFloat) -> CGFloat {
        switch self {
        case .small: min(wanted, 330)
        case .grid: min(wanted, 160)
        case .local, .preview, .thumb, .network: wanted
        }
    }

    /// An original can take seconds to open, and to come down much longer. What is
    /// ready on the phone is there at once or not at all.
    var patience: Duration {
        switch self {
        case .local: .seconds(10)
        case .preview, .thumb, .small, .grid: .seconds(3)
        case .network: .seconds(45)
        }
    }
}

/// How small a picture may be and still be judged.
enum JudgedPicture {
    /// Measured on 200 photographs, each against itself at the 512 pixels the scan
    /// asks for. The feature print has moved by 0.39 at 342 pixels, by 0.44 at 320
    /// and by 0.52 at 256, in the middle of them. Two photographs of one scene are
    /// 0.48 apart (`sceneGroupDistance`): below this, a photograph and its
    /// neighbour would no longer be known to show the same thing.
    static let smallestSide = 320

    /// - Parameter own: the longer side of the photograph itself, 0 when nobody
    ///   knows it. One that was never larger is judged as it is.
    static func isEnough(_ picture: CGImage, of own: Int) -> Bool {
        let side = max(picture.width, picture.height)
        return side >= smallestSide || own > 0 && Double(side) >= Double(own) * 0.9
    }
}

/// Which ways have brought pictures since the app was opened. For the trace, and to
/// leave out the ways that bring nothing on this phone.
final class PictureWays: Sendable {
    static let shared = PictureWays()

    private struct Count {
        var asked = 0
        /// How many of each size it brought, by the longer side.
        var sides: [Int: Int] = [:]
        /// And of those that were too small to be judged.
        var tooSmall: [Int: Int] = [:]
        var silent = 0
        var silentInARow = 0
    }

    private struct State {
        var counts: [PictureWay: Count] = [:]
        var without = 0
        var isNews = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// So many photographs in a row for which a way had nothing at all.
    static let fruitless = 48
    /// So many questions in a row that were never answered. Each cost its patience.
    static let silences = 3

    /// The first and the last are always asked. One that has never brought anything
    /// is not asked about every photograph of a large library.
    func isWorthAsking(_ way: PictureWay) -> Bool {
        if way == .local || way == .network { return true }
        return state.withLock { state in
            guard let count = state.counts[way] else { return true }
            return count.silentInARow < Self.silences
                && (count.asked < Self.fruitless || !count.sides.isEmpty)
        }
    }

    func note(_ way: PictureWay, picture: CGImage?, isEnough: Bool, wasSilent: Bool) {
        let side = picture.map { max($0.width, $0.height) }
        state.withLock { state in
            state.isNews = true
            var count = state.counts[way] ?? Count()
            count.asked += 1
            count.silentInARow = wasSilent && !isEnough ? count.silentInARow + 1 : 0
            if wasSilent { count.silent += 1 }
            if let side, isEnough {
                count.sides[side, default: 0] += 1
            } else if let side {
                count.tooSmall[side, default: 0] += 1
            }
            state.counts[way] = count
        }
    }

    /// No way brought this one.
    func noteWithout() {
        state.withLock {
            $0.isNews = true
            $0.without += 1
        }
    }

    /// One line for the trace: what each way was asked and brought, and the size in
    /// the middle of what it brought. Nil when nothing was asked since the last line.
    func newLine() -> [String: Double]? {
        state.withLock { state in
            guard state.isNews else { return nil }
            state.isNews = false
            var line = ["without": Double(state.without)]
            for (way, count) in state.counts {
                let name = way.rawValue.replacing("fetch.", with: "")
                line["\(name).asked"] = Double(count.asked)
                line[name] = Double(count.sides.values.reduce(0, +))
                line["\(name).px"] = Self.middle(of: count.sides)
                if !count.tooSmall.isEmpty {
                    line["\(name).tooSmall"] = Double(count.tooSmall.values.reduce(0, +))
                    line["\(name).tooSmall.px"] = Self.middle(of: count.tooSmall)
                }
                if count.silent > 0 { line["\(name).silent"] = Double(count.silent) }
            }
            return line
        }
    }

    private static func middle(of sides: [Int: Int]) -> Double? {
        let half = (sides.values.reduce(0, +) + 1) / 2
        var passed = 0
        for side in sides.keys.sorted() {
            passed += sides[side] ?? 0
            if passed >= half { return Double(side) }
        }
        return nil
    }
}

/// Asks for one photograph, way after way, until a picture is large enough to be
/// judged.
struct PictureLadder: Sendable {
    /// The longer side of the photograph itself.
    var own: Int
    var ways = PictureWays.shared

    func climb(
        mayUseNetwork: Bool,
        ask: (PictureWay) async -> LibraryRequest<CGImage>.Outcome
    ) async -> CGImage? {
        for way in PictureWay.allCases where way != .network || mayUseNetwork {
            guard ways.isWorthAsking(way) else { continue }
            let start = ContinuousClock.now
            let heard = await ask(way)
            // What was called off half way says nothing about the way.
            if Task.isCancelled { return nil }
            let isEnough = heard.value.map { JudgedPicture.isEnough($0, of: own) } ?? false
            ways.note(
                way, picture: heard.value, isEnough: isEnough, wasSilent: heard.gaveUp
            )
            let took = start.duration(to: .now)
            guard isEnough, let picture = heard.value else {
                // What it costs to be told that there is nothing.
                await StageProfiler.shared.record(
                    "fetch.nothing", duration: took, itemCount: 0
                )
                continue
            }
            await StageProfiler.shared.record(way.rawValue, duration: took, itemCount: 1)
            return picture
        }
        ways.noteWithout()
        return nil
    }
}

extension LibraryRequest where Value == CGImage {
    /// The largest picture of all that come.
    static func largest(
        patience: Duration, of own: Int,
        _ question: (@escaping @Sendable (Answer) -> Void) -> @Sendable () -> Void
    ) async -> Outcome {
        await ask(
            patience: patience,
            isBetter: { $0.width * $0.height > $1.width * $1.height },
            isEnough: { JudgedPicture.isEnough($0, of: own) },
            question
        )
    }
}
