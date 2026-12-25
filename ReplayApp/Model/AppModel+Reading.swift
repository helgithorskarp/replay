import AVFoundation
import Foundation
import ReplayCore

/// Reading the photographs that are about to be shown.
///
/// The scan never reads words: that one request costs more than all the others
/// together, and it is needed for a few hundred photographs, not for the roll.
/// So a post is read just before it joins the feed, and `posts` stops at the
/// first photograph nobody has read (`ReadBeforeShow`).
extension AppModel {
    /// How much of the queue a reader may reach.
    var clearedDepth: Int { clearedDepth(of: persisted.feedState.queue) }

    func clearedDepth(of queue: [PostSpec]) -> Int {
        queue.firstIndex { !isCleared($0) } ?? queue.count
    }

    func isCleared(_ post: PostSpec) -> Bool {
        post.orderedAssetIDs.allSatisfy { id in
            if clearedAssetIDs.contains(id) { return true }
            guard ReadBeforeShow.isCleared(persisted.signals[id]),
                  !isOwnPage(id) else { return false }
            clearedAssetIDs.insert(id)
            return true
        }
    }

    /// Whether Replay made this picture itself. The file says so, and it is
    /// read together with the words, after the feed was arranged.
    private func isOwnPage(_ id: String) -> Bool {
        stagedOrigins[id] == .madeByReplay
            || assetsByStableID[id]?.sourceHints.contains(.madeByReplay) == true
    }

    /// Arranges the feed, and reads what its first `depth` posts want to show
    /// before anybody can see them.
    ///
    /// Reading can take a photograph out (it was somebody's papers, or came
    /// off the web) and can put a name to a place, so the feed is arranged
    /// again when it taught the app something. New posts can move up when it
    /// does, and they are read too. A post still unread after that is left out
    /// rather than waited for.
    ///
    /// - Parameter libraryIsRead, base: see `runPipeline`.
    /// - Parameter settled: posts the reader already has. They are not read
    ///   again and not judged again.
    /// - Parameter placing: puts the posts in the order they will be shown in,
    ///   before the first of them are read.
    /// - Returns: nil when the pass was called off half way.
    func rebuiltFeed(
        readingThrough depth: Int,
        asWholeFeed: Bool = false,
        libraryIsRead: Bool = true,
        around base: [PostSpec]? = nil,
        settled: Set<String> = [],
        passGen: Int,
        placing: (([PostSpec]) -> [PostSpec])? = nil
    ) async -> ReplayPipelineOutput? {
        @MainActor func arranged() async -> ReplayPipelineOutput {
            var output = await runPipeline(
                asWholeFeed: asWholeFeed, libraryIsRead: libraryIsRead, around: base
            )
            if let placing { output.state.queue = placing(output.state.queue) }
            return output
        }
        var promised = promisedPostIDs
        var output = await arranged()
        for round in 0..<4 {
            guard !Task.isCancelled, passGen == passGeneration else { return nil }
            output.state.queue.removeAll {
                !settled.contains($0.id) && wasRefused($0)
            }
            let unread = ReadBeforeShow.unread(
                in: output.state.queue.filter { !settled.contains($0.id) },
                through: depth, signals: persisted.signals
            )
            guard !unread.isEmpty else { break }
            let lesson = await read(
                unread,
                width: scoringWidth,
                passGen: passGen
            )
            if lesson.isWorthArranging(inRound: round) {
                promised = promisedPostIDs
                output = await arranged()
            }
        }
        guard !Task.isCancelled, passGen == passGeneration else { return nil }
        var position = 0
        output.state.queue.removeAll { post in
            defer { position += 1 }
            return position < depth && !settled.contains(post.id)
                && !isCleared(post)
        }
        keepWhatWasReached(since: promised, in: &output)
        return output
    }

    /// Reads the posts of a finished feed that nobody has read yet, from the
    /// top, and shows each as it is done. One that turns out to hold somebody's
    /// papers, or a page Replay made, leaves.
    func readTheRestOfTheFeed(passGen: Int) async {
        while !Task.isCancelled, passGen == passGeneration {
            let queue = persisted.feedState.queue
            let next = queue.filter {
                $0.id != heldDeletedPostID && !isCleared($0)
            }.prefix(8)
            guard !next.isEmpty else { return }
            _ = await read(
                ReadBeforeShow.unread(
                    in: Array(next), through: .max, signals: persisted.signals
                ),
                width: scoringWidth,
                passGen: passGen
            )
            guard !Task.isCancelled, passGen == passGeneration else { return }
            let refused = Set(next.filter { !isCleared($0) }.map(\.id))
            setQueue(persisted.feedState.queue.filter { !refused.contains($0.id) })
            publishPersistedState()
            if phase == .indexing, !posts.isEmpty { arrive() }
        }
    }

    private var promisedPostIDs: Set<String> {
        Set(persisted.feedState.streamingReveal?.revealedPostIDs ?? [])
    }

    /// Puts back the posts somebody turned to while `output` was being made.
    private func keepWhatWasReached(
        since promised: Set<String>, in output: inout ReplayPipelineOutput
    ) {
        guard let reveal = persisted.feedState.streamingReveal else { return }
        let late = Set(reveal.revealedPostIDs).subtracting(promised)
        guard !late.isEmpty else { return }
        output.state.queue = StreamingRevealPolicy.keeping(
            reached: persisted.feedState.queue.filter {
                late.contains($0.id) && isCleared($0)
            },
            in: output.state.queue, state: reveal
        )
    }

    /// Whether a post holds a photograph that was read and may not be shown,
    /// or that nobody could read.
    private func wasRefused(_ post: PostSpec) -> Bool {
        post.orderedAssetIDs.contains { id in
            guard let signal = persisted.signals[id] else { return true }
            return signal.textReadLongestSide != nil && !ReadBeforeShow.isCleared(signal)
        }
    }

    /// What reading a batch of photographs changed, the least first.
    enum Lesson: Int, Comparable {
        case nothing
        /// Words, or a camera's name: it can put a name to a place.
        case learned
        /// The file names no camera, so the rules for saved pictures now have
        /// something to say about it, and have not said it yet.
        case doubted
        case refused

        static func < (one: Lesson, other: Lesson) -> Bool {
            one.rawValue < other.rawValue
        }

        /// A name for a place is worth one more arrangement, not four. A
        /// photograph that should not be shown is worth every one.
        func isWorthArranging(inRound round: Int) -> Bool {
            self >= .doubted || (self == .learned && round == 0)
        }
    }

    /// Reads photographs, a few at a time, and says what came of it.
    func read(_ ids: [String], width: Int, passGen: Int) async -> Lesson {
        var waiting = ids.compactMap { assetsByStableID[$0] }.makeIterator()
        var lesson = Lesson.nothing
        var headers: [String: Bool] = [:]
        await withTaskGroup(of: ReadPhotograph.self) { group in
            @MainActor func dispatch() -> Bool {
                guard let record = waiting.next() else { return false }
                let library = photoLibrary
                let reader = vision
                let probes = Self.headerIsUnread(record)
                group.addTask {
                    await Self.read(record, probes: probes, library: library, vision: reader)
                }
                return true
            }
            for _ in 0..<width where !dispatch() { break }
            while let result = await group.next() {
                guard !Task.isCancelled, passGen == passGeneration else {
                    group.cancelAll()
                    return
                }
                lesson = max(lesson, await keep(result, headers: &headers))
                _ = dispatch()
            }
        }
        applyCameraMetadataUpdates(&headers)
        return lesson
    }

    /// Writes down what was read, in memory and in the journal a killed app
    /// carries on from.
    private func keep(
        _ result: ReadPhotograph, headers: inout [String: Bool]
    ) async -> Lesson {
        let id = result.assetID
        var lesson = Lesson.nothing
        if let hasMake = result.hasCameraMake {
            headers[id] = hasMake
            lesson = hasMake ? .learned : .doubted
        }
        if let origin = result.origin {
            stagedOrigins[id] = origin
            clearedAssetIDs.remove(id)
            lesson = .refused
        }
        if let words = result.words {
            persisted.signals[id]?.recognizedText = words.lines.isEmpty ? nil : words.lines
            persisted.signals[id]?.textReadLongestSide = words.longestSide
            if !ReadBeforeShow.isCleared(persisted.signals[id]) {
                lesson = .refused
            } else if !words.lines.isEmpty, lesson == .nothing {
                lesson = .learned
            }
        } else {
            // Nobody could read it, so it cannot be shown. It goes back to the
            // photographs that could not be looked at, and is tried again with
            // them.
            persisted.signals.removeValue(forKey: id)
            persisted.cropHints.removeValue(forKey: id)
            persisted.ioFailureReasons[id] = "could-not-be-read"
            lesson = .refused
        }
        notePassHeartbeat()
        try? await persistence.appendVisionCheckpoint(
            assetID: id,
            signal: persisted.signals[id],
            cropHint: persisted.cropHints[id],
            failureReason: persisted.ioFailureReasons[id],
            hasCameraMake: headers[id],
            origin: stagedOrigins[id]
        )
        return lesson
    }

    /// One photograph read off the main actor.
    struct ReadPhotograph: Sendable {
        let assetID: String
        /// nil when nobody could read it, which is not the same as no words.
        let words: (lines: [RecognizedTextLine], longestSide: Double)?
        let hasCameraMake: Bool?
        let origin: SourceHint?
    }

    /// Enough pixels for a sign across a street and for the strip at the foot
    /// of a passport. Twice this reads little more and takes far longer.
    nonisolated private static let readingLongestSide: CGFloat = 1_024

    nonisolated private static func read(
        _ record: AssetRecord,
        probes: Bool,
        library: PhotoLibraryAdapter,
        vision: VisionAdapter
    ) async -> ReadPhotograph {
        let id = record.stableID
        let start = ContinuousClock.now
        var words: (lines: [RecognizedTextLine], longestSide: Double)?
        if record.mediaType == .video {
            if let clip = await library.localAVAsset(assetID: id, allowNetwork: false) {
                words = await vision.readWords(in: clip)
            }
        } else {
            // The original when it is on the phone, else the copy that was
            // looked at.
            var image = await library.localHighResolutionCGImage(
                assetID: id, longestSide: readingLongestSide
            )
            if image == nil { image = await library.localCGImage(assetID: id)?.image }
            if let image, let lines = await vision.readWords(in: image) {
                words = (lines, Double(max(image.width, image.height)))
            }
        }
        let probe = probes ? await library.provenanceProbe(assetID: id) : (nil, nil)
        await StageProfiler.shared.record(
            "app.text-read", duration: start.duration(to: .now), itemCount: 1
        )
        return ReadPhotograph(
            assetID: id, words: words,
            hasCameraMake: probe.0, origin: probe.1
        )
    }
}
