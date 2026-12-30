/// Which song each page plays. Nothing else decides it. It knows songs and posts by their
/// names only: the app tells it what can be played, asks it, and tells it what happened.
struct SongLedger {
    /// The songs that can be played: the reader's own if there are any, else the app's.
    var playable: [String] = []
    /// Songs that step in only where there is no other.
    var unwanted: Set<String> = []
    /// Under each post the song somebody asked for with "Another song", after those the post
    /// has had before it. A song alone is one that a heart keeps.
    var chosen: [String: [String]] = [:]
    /// The song each post has by itself. It may be one that cannot be played.
    var given: [String: String] = [:]
    /// The song whose turn it is after this one, for this post, without some. It names only
    /// others that can be played, and nil where there is none.
    var next: (_ song: String, _ post: String, _ without: Set<String>) -> String? = { _, _, _ in nil }

    /// What each page has played in front since the app was opened.
    private(set) var heard: [String: String] = [:]
    private(set) var front: String?
    /// The page the reader came to this one from.
    private var from: String?
    /// The song that "Another song" has just sent away from the page in front.
    private var sentAway: String?

    // MARK: The question

    /// The song this post plays, or would play if somebody turned to it now.
    func song(of post: String, in row: [String]) -> String? {
        let beside = neighbours(of: post, in: row)
        let plays = Set(beside.compactMap(play))
        let written = Set(beside.compactMap(writtenDown))
        let had = Set(chosen[post] ?? [])
        // The page that was heard right before this one.
        let before = (post == front ? from : front).flatMap { beside.contains($0) ? play($0) : nil }

        if let song = writtenDown(for: post) {
            // Two pages with one song meet where the page between them has left.
            let isPlaying = post == front && heard[post] == song
            guard song == before, !isPlaying, !wasAskedFor(post) else { return song }
            return pick(after: song, for: post, [had.union(plays), plays, written]) ?? song
        }
        let gone = had.union([sentAway].compactMap { post == front ? $0 : nil })
        let own = given[post]
        if let own, playable.contains(own), !gone.union(plays).contains(own) { return own }
        // The search for another song goes on from the one that would not open.
        let start = post == front && sentAway != nil ? heard[post] : own
        let never = Set([post == front ? sentAway : nil, before].compactMap(\.self))
        return pick(after: start ?? "", for: post, [
            gone.union(plays).union(never), gone.union(written).union(never),
            gone.union(never), never, [],
        ])
    }

    // MARK: What happens

    /// This page is in front now and plays this song. Nil is a place without a song.
    mutating func turn(to post: String?, playing song: String?) {
        if post != front { (from, front, sentAway) = (front, post, nil) }
        if let post { heard[post] = song }
    }

    /// Somebody wants another song with this post. Nil when there is no other.
    mutating func another(for post: String, in row: [String]) -> String? {
        guard let current = post == front ? heard[post] : song(of: post, in: row) else { return nil }
        var had = chosen[post] ?? []
        // The one a heart keeps was not asked for.
        if had.count == 1 { had = [] }
        if had.last != current { had.append(current) }
        let beside = neighbours(of: post, in: row)
        let wishes = [
            neighbours(of: post, in: row, within: 3).compactMap(play),
            beside.compactMap(play), beside.compactMap(writtenDown),
            beside.filter(wasAskedFor).compactMap(writtenDown),
        ]
        let all = [Set(had), [current]].flatMap { past in wishes.map { past.union($0) } }
        guard let song = pick(after: current, for: post, all + [[current]]), song != current
        else { return nil }
        // Every song has been heard here, so it begins again.
        if had.contains(song) { had = had[0] == current ? [current] : [had[0], current] }
        chosen[post] = had + [song]
        turn(to: post, playing: song)
        (from, sentAway) = (nil, current)
        return song
    }

    /// The page in front asks again: its song would not open, or the songs are others now.
    mutating func again(in row: [String]) -> String? {
        guard let front, let song = song(of: front, in: row) else { return nil }
        let before = heard[front]
        if let sentAway, song != before {
            // This is what "Another song" has led to.
            var had = (chosen[front] ?? []).filter { $0 != song && $0 != before }
            if song != sentAway, !had.contains(sentAway) { had.append(sentAway) }
            chosen[front] = had + [song]
            // There was no other, so it is not sent away after all.
            if song == sentAway { self.sentAway = nil }
        }
        heard[front] = song
        return song
    }

    // MARK: Reading it

    /// A page in front writes down what it plays, also what somebody has just asked for,
    /// so this is the later of the two.
    private func writtenDown(for post: String) -> String? {
        [heard[post], chosen[post]?.last].compactMap(\.self).first {
            playable.contains($0) && !(post == front && $0 == sentAway)
        }
    }

    private func play(_ post: String) -> String? { writtenDown(for: post) ?? given[post] }

    private func wasAskedFor(_ post: String) -> Bool {
        guard let songs = chosen[post], songs.count > 1 else { return false }
        return songs.last == writtenDown(for: post)
    }

    private func neighbours(of post: String, in row: [String], within reach: Int = 1) -> [String] {
        guard let place = row.firstIndex(of: post) else { return [] }
        return row[max(0, place - reach)..<min(row.count, place + reach + 1)].filter { $0 != post }
    }

    /// The next song in turn that keeps the first of these wishes that can be kept. The song
    /// itself comes last.
    private func pick(after song: String, for post: String, _ wishes: [Set<String>]) -> String? {
        for wish in wishes {
            for without in [wish.union(unwanted), wish] {
                if let next = next(song, post, without) { return next }
                if playable.contains(song), !without.contains(song) { return song }
            }
        }
        return nil
    }
}
