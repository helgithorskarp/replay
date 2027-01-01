import Foundation
import ReplayCore
import Testing

/// What the papers say about a deleted photo and about backups, beside what the code does.
@Suite("What we say is kept")
struct PaperTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Without line breaks, so a sentence is found wherever it is broken.
    private static func text(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func paragraph(of path: String, from start: String, to end: String) throws -> String {
        let text = try text(path)
        let from = try #require(text.range(of: start))
        let to = try #require(text.range(of: end, range: from.upperBound..<text.endIndex))
        return String(text[from.lowerBound..<to.lowerBound])
    }

    /// A loved, a hidden and a told post, all of one photo that is deleted afterwards.
    private static func stateAfterDeleting() throws -> FeedState {
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let post = PostSpec(
            id: "post", archetype: .heroShot, orderedAssetIDs: ["deleted"],
            cropRects: ["deleted": NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)],
            headline: "Kitchen", subhead: "", trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .hero, clusterID: "cluster", candidateID: "candidate"),
            cohesionScore: 1,
            captionInputs: CaptionInputs(
                startDate: day, endDate: day, season: .autumn, assetCount: 1,
                peopleCount: 3, largestFaceArea: 0.25, leadFaceCount: 2
            )
        )
        var state = TellingHistory.record(post, in: FeedState(queue: [post]), wasSeen: true)
        state.readerChoices.love(post, at: day)
        state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: day, isStory: true))
        // All the app does about it: the photo leaves the queue, and is not shown in Loved.
        state.queue = state.queue.compactMap {
            $0.removing(["deleted"], assets: [:], deviceTimeZone: .gmt, configuration: .init())
        }
        #expect(state.queue.isEmpty)
        #expect(state.readerChoices.readableLoved { $0 != "deleted" }.isEmpty)
        return try JSONDecoder().decode(FeedState.self, from: JSONEncoder().encode(state))
    }

    @Test("The answer to Apple says what stays of a face when its photo is deleted")
    func faces() throws {
        let state = try Self.stateAfterDeleting()
        let kept = try [
            #require(state.readerChoices.loved.first).post, #require(state.readerChoices.hidden.first).post,
        ]
        for post in kept {
            #expect(post.orderedAssetIDs == ["deleted"])
            #expect(post.captionInputs?.peopleCount == 3)
            #expect(post.captionInputs?.largestFaceArea == 0.25)
            #expect(post.captionInputs?.leadFaceCount == 2)
            #expect(post.cropRects["deleted"] != nil)
        }
        let stored = try Self.paragraph(
            of: "docs/app-store.md", from: "**What of it is stored", to: "**How long is it kept"
        )
        let howLong = try Self.paragraph(
            of: "docs/app-store.md", from: "**How long is it kept", to: "**Is it shared"
        )
        for note in ["how large the largest face is", "the picture it opens on", "which part of a photo", "photo and video"] {
            #expect(stored.contains(note), "\(note)")
        }
        #expect(howLong.contains("loved or hid"))
        #expect(howLong.contains("how many people"))
        #expect(howLong.contains("largest face"))
        #expect(howLong.contains("which part of each photo"))
    }

    @Test("The policy names all that stays of a deleted photo")
    func policy() throws {
        let told = try Self.stateAfterDeleting().tellingHistory.values.flatMap(\.self)
        #expect(told.map(\.assetIDs) == [["deleted"]])
        #expect(told.map(\.headline) == ["Kitchen"])
        let deleted = try Self.paragraph(
            of: "ReplayApp/UI/Legal/PrivacyPolicy.md", from: "When you delete a photo", to: "The names of places"
        )
        for left in ["small copy", "numbers", "list of posts", "loved or hid", "Start over"] {
            #expect(deleted.contains(left), "\(left)")
        }
    }

    /// All three papers say that the small copy goes, and when it does not.
    @Test("The small copy of a deleted photo goes, unless only some photos are allowed")
    func smallCopy() throws {
        let code = try Self.text("ReplayApp/Infrastructure/AppPersistence.swift")
        #expect(code.contains("authorizationStatus == .authorized else { return nil }"))
        #expect(code.contains("embeddings.keepOnly(all") && code.contains("plates.keepOnly(all"))
        let policy = try Self.text("ReplayApp/UI/Legal/PrivacyPolicy.md")
        #expect(policy.contains("its small copy and its numbers go soon after"))
        #expect(policy.contains("unless you let it see only some of your photos"))
        let answer = try Self.text("docs/app-store.md")
        #expect(answer.contains("Its grey copy and its row of numbers go shortly after"))
        #expect(answer.contains("unless the app may see only some of the photos"))
        let readme = try Self.text("README.md")
        #expect(readme.contains("records of a deleted photo are taken out"))
        #expect(readme.contains("with limited access they stay"))
    }

    /// An empty library looks like one out of reach, so everything waits a day, and a full
    /// iPhone has no room for the new file. All three papers say both.
    @Test("The papers say how long all stays when no photo is left, and when the iPhone is full")
    func whenItStays() throws {
        let persistence = try Self.text("ReplayApp/Infrastructure/AppPersistence.swift")
        #expect(persistence.contains("guard let all = await library(), isEmpty || !all.isEmpty else { return true }"))
        // Without a finished pass there is no date, and nothing is taken out.
        #expect(persistence.contains("takeOutDeletedSoon(after: state.checkpoint.lastCompletedAt, isEmpty: state.assets.isEmpty)"))
        #expect(persistence.contains("(after pass: Date?, isEmpty: Bool) { guard let pass, pass != takenOutAfter else { return }"))
        let model = try Self.text("ReplayApp/AppModel.swift")
        #expect(model.contains("if assets.isEmpty, !persisted.assets.isEmpty {"))
        #expect(model.contains("if Date.now.timeIntervalSince(since) < 86_400 {"))
        let sidecar = try Self.text("ReplayApp/Infrastructure/SidecarFile.swift")
        #expect(sidecar.contains("try requireRoomForTheReader(besides: size"))
        let policy = try Self.paragraph(
            of: "ReplayApp/UI/Legal/PrivacyPolicy.md", from: "When you delete a photo", to: "The names of places"
        )
        #expect(policy.contains("once your first feed is finished and your iPhone has room for a new file without them"))
        #expect(policy.contains("until Manstu looks again a day or more after it first found your library empty"))
        let answer = try Self.paragraph(
            of: "docs/app-store.md", from: "**How long is it kept", to: "**Is it shared"
        )
        #expect(answer.contains("once the first feed is finished and the phone has room for a new file without them"))
        #expect(answer.contains("until the app runs a day or more after it first found the library empty"))
        let readme = try Self.paragraph(of: "README.md", from: "## Privacy", to: " ## ")
        #expect(readme.contains("once the first feed is finished and there is room to write the file anew"))
        #expect(readme.contains("until the app runs a day or more after it first found the library empty"))
    }

    /// Printed words on a bus name a place as a sign does, and a still picture of the earth has
    /// a far side.
    @Test("The policy says where the names of places come from, and what the earth shows")
    func places() throws {
        let policy = try Self.text("ReplayApp/UI/Legal/PrivacyPolicy.md")
        #expect(policy.contains("a list inside the app, or from words in your photos, such as those on a sign."))
        #expect(policy.contains("it shows one side of the earth, with a light at each place in your feed there"))
        #expect(try Self.text("README.md").contains("one side of the earth, with a light at each place of the feed there"))
    }

    @Test("The README names everything that goes into a backup")
    func backup() throws {
        let says = try Self.paragraph(of: "README.md", from: "## Privacy", to: " ## ")
        // `next` is there only between a write and its move.
        let files = try Self.text("ReplayApp/Infrastructure/ReaderFile.swift")
            .matches(of: /"(reader-v1[\w.]*\.json)"/).map { String($0.1) }
            .filter { !$0.contains(".next.") }
        #expect(files.count == 2)
        for file in files { #expect(says.contains(file), "\(file)") }
        #expect(says.contains("settings"))
        #expect(says.contains("own songs"))
        #expect(!says.contains("one file that goes into a backup"))
    }
}
