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

    init(of state: PersistedReplayState) {
        feedState = state.feedState
        feedState.queue = []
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
    }

    /// Puts it back beside the index that was read, or beside an empty one when
    /// there was none to read.
    func restore(into state: inout PersistedReplayState, indexSurvived: Bool) {
        guard !indexSurvived || generation >= state.generation else { return }
        let posts = state.feedState
        state.feedState = feedState
        // These describe the posts, so they stay with the posts.
        state.feedState.queue = posts.queue
        state.feedState.rulesEpoch = posts.rulesEpoch
        // How far they have read is theirs. That there is a feed to read is
        // not: opened a moment before a kill, or on a full iPhone, it never
        // reached the index, and a feed believed open is not made again.
        if posts.streamingReveal?.isOpen != true {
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
    /// Holds nothing but room. A heart given on a full iPhone is written in its place.
    private let spareURL: URL
    private let fileManager: FileManager
    /// What is on disk now, so saying the same thing twice costs nothing.
    private var written: Data?

    init(root: URL, fileManager: FileManager) {
        url = root.appending(path: "reader-v1.json")
        earlierURL = root.appending(path: "reader-v1.earlier.json")
        nextURL = root.appending(path: "reader-v1.next.json")
        spareURL = root.appending(path: "reader-v1.spare")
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
        let data = try encoder.encode(part)
        guard data != written else { return }
        do {
            try put(data)
        } catch {
            guard (try? fileManager.removeItem(at: spareURL)) != nil else { throw error }
            try put(data)
        }
        written = data
        keepSpareRoom(for: data.count)
    }

    private func put(_ data: Data) throws {
        try data.write(
            to: nextURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: earlierURL)
            try fileManager.moveItem(at: url, to: earlierURL)
        }
        try fileManager.moveItem(at: nextURL, to: url)
    }

    /// Set aside while there is plenty, for this file at several times its size.
    private func keepSpareRoom(for bytes: Int) {
        let kept = (try? fileManager.attributesOfItem(atPath: spareURL.path)[.size]) as? Int
        guard kept ?? 0 < 2 * bytes else { return }
        let wanted = max(256 * 1_024, 4 * bytes)
        guard (try? requireRoomForTheReader(besides: wanted, at: spareURL)) != nil,
              (try? Data(count: wanted).write(
                  to: spareURL, options: .completeFileProtectionUntilFirstUserAuthentication
              )) != nil
        else { return }
        leaveOutOfBackup(spareURL)
    }

    mutating func remove() {
        for file in [url, earlierURL, nextURL, spareURL] {
            try? fileManager.removeItem(at: file)
        }
        written = nil
    }
}
