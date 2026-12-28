import Foundation
import ReplayCore

/// What the reader did, in a file of its own. The index is large and can be
/// made again; what the reader loved, hid and chose, and how far they have
/// read, is small and cannot. So it is written on every change, it is the one
/// file that goes into the backup, and it does not go down with the index.
struct ReaderPart: Codable, Equatable, Sendable {
    /// Everything in the feed's state except the posts. The whole value and not
    /// a list of fields, so a choice added later is saved without anyone
    /// remembering to.
    var feedState: FeedState
    var preferences: UserPreferences
    /// Which save of the index this belongs beside. The index carries a copy of
    /// all this too, and after a kill between the two writes the higher number
    /// is the later one.
    var generation: Int
    /// Posts that were hidden and are in the feed again, while the index on disk
    /// does not have them. Hidden no longer and nowhere else, they would be gone.
    private(set) var broughtBack: [BroughtBack] = []
    /// The feed itself, which those are picked from. Never written.
    private var feed: [PostSpec] = []
    private var library: [AssetRecord] = [] // For the marks. Not written either.

    struct BroughtBack: Codable, Equatable, Sendable { var post: PostSpec, after: String? }
    private enum CodingKeys: CodingKey { case feedState, preferences, generation, broughtBack }

    init(of state: PersistedReplayState) {
        feedState = state.feedState
        feed = feedState.queue
        feedState.queue = []
        library = state.assets
        preferences = state.preferences
        generation = state.generation
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Not forgiven here: a copy without this is not a copy, and there is a
        // whole one behind it.
        feedState = try container.decode(FeedState.self, forKey: .feedState)
        preferences = ((try? container.decodeIfPresent(
            UserPreferences.self, forKey: .preferences
        )) ?? nil) ?? UserPreferences()
        generation = ((try? container.decodeIfPresent(Int.self, forKey: .generation)) ?? nil) ?? 0
        broughtBack = (try? container.decode([BroughtBack].self, forKey: .broughtBack)) ?? []
    }

    /// `missing` are posts that were hidden, and that the index was last saved without.
    mutating func keepWhatCameBack(of missing: Set<String>) {
        broughtBack = feed.indices.filter { missing.contains(feed[$0].id) }
            .map { BroughtBack(post: feed[$0], after: $0 > 0 ? feed[$0 - 1].id : nil) }
    }

    /// What was chosen since the library was last read has no marks yet.
    mutating func markWhatWasChosen() {
        let chosen = feedState.chosenPhotographs
        var marks = feedState.readerChoices.marks.filter { chosen.contains($0.key) }
        for one in library where marks.count < chosen.count {
            guard marks[one.stableID] == nil, chosen.contains(one.stableID) else { continue }
            marks[one.stableID] = PhotographMark(one)
        }
        feedState.readerChoices.marks = marks
    }

    /// Puts it back beside the index that was read, or beside an empty one when
    /// there was none to read.
    func restore(into state: inout PersistedReplayState, indexSurvived: Bool) {
        guard !indexSurvived || generation >= state.generation else { return }
        var posts = state.feedState
        // Without an index the feed is made again, and they with it.
        for back in broughtBack where indexSurvived { posts.insert(back.post, after: back.after) }
        state.feedState = feedState
        // These describe the posts, so they stay with the posts.
        state.feedState.queue = posts.queue
        // They were made of other years than the reader has chosen since, or were not.
        state.feedState.rulesEpoch =
            posts.excludedDateRanges == feedState.excludedDateRanges ? posts.rulesEpoch : nil
        // How far they have read is theirs. Whether there is a feed to read is
        // not: opened a moment before a kill, or on a full iPhone, it never
        // reached the index, and a feed believed open is not made again. One
        // finished in such a moment is there, and believed closed it is not shown.
        if posts.streamingReveal?.isOpen != true || feedState.streamingReveal?.isOpen != true {
            state.feedState.streamingReveal = posts.streamingReveal
        }
        state.preferences = preferences
        state.generation = generation
    }
}

/// Keeps `ReaderPart` on disk with the copy before it. Owned by the actor that
/// owns the index.
struct ReaderFile {
    private let url: URL
    private let earlierURL: URL
    private let nextURL: URL
    private let fileManager: FileManager
    /// What is on disk now, so saying the same thing twice costs nothing.
    private var written: Data?

    init(root: URL, fileManager: FileManager) {
        url = root.appending(path: "reader-v1.json")
        earlierURL = root.appending(path: "reader-v1.earlier.json")
        nextURL = root.appending(path: "reader-v1.next.json")
        self.fileManager = fileManager
    }

    /// The latest copy that can be read, or nil when there is none. Throws only
    /// when a file is there and will not open, which is not the same as there
    /// being nothing in it.
    mutating func load(decoder: JSONDecoder) throws -> ReaderPart? {
        // `next` exists only when a kill fell between its write and its move,
        // and then it is the newest there is.
        for candidate in [nextURL, url, earlierURL]
        where fileManager.fileExists(atPath: candidate.path) {
            let data = try Data(contentsOf: candidate)
            guard let part = try? decoder.decode(ReaderPart.self, from: data) else {
                // Not to be kept as the good earlier copy at the next write.
                try? fileManager.removeItem(at: candidate)
                continue
            }
            if candidate == url { written = data }
            return part
        }
        return nil
    }

    /// Whole beside the old one first, then the old one steps back and the new
    /// one takes its place. Wherever a kill falls, a whole copy is left.
    mutating func save(_ part: ReaderPart, encoder: JSONEncoder) throws {
        var part = part
        part.markWhatWasChosen()
        let data = try encoder.encode(part)
        guard data != written else { return }
        written = nil // Stopped half-way, the newest copy lies under the other name.
        try data.write(
            to: nextURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: earlierURL)
            try fileManager.moveItem(at: url, to: earlierURL)
        }
        try fileManager.moveItem(at: nextURL, to: url)
        written = data
    }

    mutating func remove() {
        for file in [url, earlierURL, nextURL] {
            try? fileManager.removeItem(at: file)
        }
        written = nil
    }
}
