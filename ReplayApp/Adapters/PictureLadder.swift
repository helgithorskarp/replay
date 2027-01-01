import CoreGraphics
import Foundation
import os

/// The ways to ask for a photograph's pixels, in the order they are tried.
///
/// With "Optimize iPhone Storage" most originals are only in iCloud, and the phone
/// keeps a small copy of each: 360 pixels on the shorter side, so 480 by 360 of what
/// the camera takes. Asked for more than that, iOS 26.5 says that the photograph is in
/// iCloud. Asked for less, it hands the copy over. The iOS before gave it to
/// `.fastFormat`, which only gets an error now. That has changed once and can change
/// again, so the other ways are tried too, and the trace says which of them brought
/// something (`PictureWays`).
enum PictureWay: String, CaseIterable, Sendable {
    /// As good as it was asked for, out of what is on the phone.
    case local = "fetch.local"
    /// The copy the phone keeps, as large as it is kept.
    case small = "fetch.small"
    /// Whatever the phone has of it, however many answers that takes.
    case preview = "fetch.preview"
    /// Whatever the phone has at hand, in one answer.
    case thumb = "fetch.thumb"
    /// As small as in the grid of Photos.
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

    /// An original can take seconds to open. What is ready on the phone is there at once
    /// or not at all. What comes down says so while it does (`atMost`), and silence
    /// this long is a network that leads nowhere.
    var patience: Duration {
        switch self {
        case .local, .network: .seconds(10)
        case .preview, .thumb, .small, .grid: .seconds(3)
        }
    }

    var atMost: Duration { self == .network ? .seconds(45) : patience }
}

/// How small a picture may be and still be judged.
enum JudgedPicture {
    /// Measured on 200 photographs, each against itself at the 512 pixels the scan
    /// asks for. In the middle of them the feature print has moved by 0.14 at 480
    /// pixels, by 0.39 at 342, by 0.44 at 320 and by 0.52 at 256. Two photographs of
    /// one scene are 0.48 apart (`sceneGroupDistance`): below this, a photograph and
    /// its neighbour would no longer be known to show the same thing.
    static let smallestSide = 320

    /// - Parameter own: the longer side of the photograph itself, 0 when nobody
    ///   knows it. One that was never larger is judged as it is.
    static func isEnough(_ picture: CGImage, of own: Int) -> Bool {
        let side = max(picture.width, picture.height)
        return side >= smallestSide || own > 0 && Double(side) >= Double(own) * 0.9
    }
}

/// A photograph as large as words are read off it.
struct ReadablePicture: Sendable {
    var image: CGImage
    /// It has just come out of iCloud.
    var wasFetched: Bool

    /// PhotoKit may hand back less than it was asked for. Nobody can tell somebody's
    /// papers by the small copy the phone keeps.
    ///
    /// - Parameter side, own: the longer side of the picture, and of the photograph.
    static func isEnough(_ side: Int, of own: Int, wanted: CGFloat) -> Bool {
        let whole = own > 0 ? min(Double(own), wanted) : wanted
        return Double(side) >= whole * 0.9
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
        var lastSilence: ContinuousClock.Instant?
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
    /// Then it is asked again after this long. Photos may only have been busy.
    static let rest: Duration = .seconds(60)

    /// The first and the last are always asked, and so is one that has brought something. One
    /// that never has is not asked about every photograph of a large library.
    func isWorthAsking(_ way: PictureWay, at now: ContinuousClock.Instant = .now) -> Bool {
        if way == .local || way == .network || hasBrought(way) { return true }
        return state.withLock { state in
            guard let count = state.counts[way] else { return true }
            let hasRested = count.lastSilence.map { now - $0 > Self.rest } ?? true
            return (count.silentInARow < Self.silences || hasRested) && count.asked < Self.fruitless
        }
    }

    /// Something large enough, since the app was opened.
    func hasBrought(_ way: PictureWay) -> Bool {
        state.withLock { $0.counts[way]?.sides.isEmpty == false }
    }

    func note(_ way: PictureWay, picture: CGImage?, isEnough: Bool, wasSilent: Bool) {
        let side = picture.map { max($0.width, $0.height) }
        state.withLock { state in
            state.isNews = true
            var count = state.counts[way] ?? Count()
            count.asked += 1
            count.silentInARow = wasSilent && !isEnough ? count.silentInARow + 1 : 0
            if wasSilent {
                count.silent += 1
                count.lastSilence = .now
            }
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

/// Photographs and films on this phone that Photos says it cannot open. Of one that is in iCloud
/// it says that. If it says anything else, no Wi-Fi brings it. If it says nothing, nobody knows
/// (`isUnheard`), and it is asked again.
final class UnopenedFiles: Sendable {
    static let shared = UnopenedFiles()

    private let damaged = OSAllocatedUnfairLock(initialState: Set<String>())
    /// The ways in which one was asked for and Photos said nothing, nil for what its file says,
    /// and whether it answered others at the time.
    private let unheard = OSAllocatedUnfairLock(initialState: [String: [PictureWay?: Bool]]())

    func contains(_ id: String) -> Bool { damaged.withLock { $0.contains(id) } }

    /// Whether Photos said nothing at all when it was asked for the original on this phone.
    func isUnheard(_ id: String) -> Bool { unheard.withLock { $0[id]?[.local] != nil } }

    /// Whether it did when it was asked for that, or for a small copy in a way that brings them.
    /// So nobody knows what there is of it on this phone.
    func isPartUnheard(_ id: String) -> Bool {
        unheard.withLock { $0[id]?.keys.contains { $0 != nil } == true }
    }

    /// Whether nobody was told what the file of one on this phone says, though it was wanted.
    func isFileUnheard(_ id: String) -> Bool {
        unheard.withLock { $0[id]?.keys.contains(nil) == true }
    }

    /// Whether nothing was said about this one alone. Each start of the app asks once more. One
    /// that was given up while Photos answered nobody has not really been asked yet.
    func wasAskedInVain(_ id: String) -> Bool {
        unheard.withLock { $0[id]?.values.allSatisfy { $0 } == true }
    }

    /// - Parameter way: nil is what its file says.
    /// - Parameter wasSilent: whether nobody else was answered either.
    func note(
        _ id: String, _ way: PictureWay? = .local, isUnheard: Bool, wasSilent: Bool = false
    ) {
        unheard.withLock { unheard in
            var ways = unheard[id] ?? [:]
            if isUnheard { ways.updateValue(!wasSilent, forKey: way) } else { ways.removeValue(forKey: way) }
            unheard[id] = ways.isEmpty ? nil : ways
        }
    }

    /// What came of asking for the original without the network, or that iCloud had it.
    ///
    /// - Parameter reason: nil when there was no error.
    func note(_ id: String, came: Bool, reason: ShareError?) {
        damaged.withLock { damaged in
            if came || reason != .failed {
                damaged.remove(id)
            } else {
                damaged.insert(id)
            }
        }
    }
}

/// Asks for one photograph, way after way, until a picture is large enough to be
/// judged.
struct PictureLadder: Sendable {
    struct Found: Sendable {
        var picture: CGImage
        var way: PictureWay
        /// The photograph itself is somewhere else.
        var isCopy: Bool { way != .local }
    }

    /// The longer side of the photograph itself.
    var own: Int
    var ways = PictureWays.shared

    func climb(
        mayUseNetwork: Bool,
        ask: (PictureWay) async -> LibraryRequest<CGImage>.Outcome
    ) async -> Found? {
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
            return Found(picture: picture, way: way)
        }
        ways.noteWithout()
        return nil
    }
}

extension LibraryRequest where Value == CGImage {
    /// The largest picture of all that come.
    static func largest(
        patience: Duration, atMost: Duration? = nil, of own: Int, isFar: Bool = false,
        _ question: (@escaping @Sendable (Answer) -> Void) -> @Sendable () -> Void
    ) async -> Outcome {
        await ask(
            patience: patience, atMost: atMost,
            isBetter: { $0.width * $0.height > $1.width * $1.height },
            isEnough: { JudgedPicture.isEnough($0, of: own) },
            isFar: isFar, question
        )
    }
}
