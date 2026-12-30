import Foundation
import ReplayCore

/// What plays with a post.
extension AppModel {
    /// The song that is reaching the reader now.
    var songHeard: FeedSong? {
        playback.songHeard.flatMap { musicLibrary?.song(at: $0) }
    }

    /// The reader's choice for this post, else one of the reader's own songs, else
    /// the one the feed gave it. `PostSpec.trackID` always holds the last, so own
    /// files never enter the feed's state. No music is part of what is shared.
    func song(for post: PostSpec) -> FeedSong? {
        guard let library = musicLibrary else { return nil }
        for id in names(of: post) {
            if let chosen = persisted.preferences.otherSongs[id]?.last,
               let song = library.song(id: chosen) { return song }
        }
        let sentAway = sentAwayForOneThatIsGone(from: post, in: library)
        let unwanted = unwantedSongs.union(sentAway)
        if let own = ownSong(for: post, in: library) {
            guard sentAway.contains(own) else { return library.song(id: own) }
            return library.another(than: own, avoiding: unwanted) ?? library.song(id: own)
        }
        guard let given = library.song(id: post.trackID) else {
            // An update has taken it out of the app. The same one steps in every time.
            let all = library.tracks.map(\.id)
            let wanted = all.filter { !unwanted.contains($0) }
            let dealt = MusicSequencePlanner.deal(wanted.isEmpty ? all : wanted, over: [post.id])
            return dealt[post.id].flatMap { library.song(id: $0) }
        }
        guard unwanted.contains(given.id) else { return given }
        return library.another(than: given.id, avoiding: unwanted) ?? given
    }

    /// The song of a post that stands among others. Turning the page has to be heard, so
    /// a post whose song the one before it plays already gets another. Loved is in the
    /// order of the hearts, and a feed moves up where a post has left.
    func song(for post: PostSpec, in row: [PostSpec]) -> FeedSong? {
        guard let library = musicLibrary,
              let place = row.firstIndex(where: { $0.id == post.id })
        else { return song(for: post) }
        measureOwnSongs()
        let unwanted = unwantedSongs
        // Another song is never the one of the next post, as long as there is a third.
        // Then only the posts right before this one that share its song matter.
        let choice = library.personalTracks.isEmpty
            ? library.tracks.count : library.personalTracks.count
        var start = place
        while start > 0, choice < 3
            || song(for: row[start - 1])?.id == song(for: row[start])?.id { start -= 1 }
        var played: FeedSong?
        for at in start...place {
            guard let own = song(for: row[at]), own.id == played?.id else {
                played = song(for: row[at])
                continue
            }
            let next = row.indices.contains(at + 1) ? song(for: row[at + 1])?.id : nil
            let beside = Set([own.id, next].compactMap(\.self))
                .union(sentAwayForOneThatIsGone(from: row[at], in: library))
            played = library.another(than: own.id, avoiding: beside.union(unwanted))
                ?? library.another(than: own.id, avoiding: beside)
                ?? library.another(than: own.id, avoiding: [])
                ?? own
        }
        return played
    }

    /// The song chosen for this post has left the app, or its file is gone. That brings
    /// back none that was sent away on the way to it.
    private func sentAwayForOneThatIsGone(
        from post: PostSpec, in library: MusicLibrary
    ) -> Set<String> {
        names(of: post).reduce(into: []) { sent, id in
            guard let heard = persisted.preferences.otherSongs[id], let chosen = heard.last,
                  library.song(id: chosen) == nil else { return }
            sent.formUnion(heard)
        }
    }

    /// The names a song may have been chosen under. A post made of several goes by the name
    /// of one of them, and a feed made anew tells what they loved under another name than the
    /// heart has.
    private func names(of post: PostSpec) -> [String] {
        guard !persisted.preferences.otherSongs.isEmpty else { return [] }
        return [post.id] + (post.madeOf ?? []).map(\.id)
            + persisted.feedState.readerChoices.loved.map(\.post).filter(post.tellsAll).map(\.id)
    }

    /// A feed made anew gives the same pictures another name. The song that was chosen for
    /// them goes along, and what was sent away is still sent away from one post and not two.
    func takeSongsAlong(from old: [PostSpec]) {
        let feed = persisted.feedState.queue
        let kept = Set(feed.map(\.id) + persisted.feedState.readerChoices.loved.map(\.id))
        for post in old where !kept.contains(post.id) {
            guard let songs = persisted.preferences.otherSongs[post.id],
                  let new = feed.first(where: { $0.tellsAll(of: post) }),
                  persisted.preferences.otherSongs[new.id] == nil else { continue }
            persisted.preferences.otherSongs[new.id] = songs
            persisted.preferences.otherSongs[post.id] = nil
        }
    }

    /// What somebody loves keeps the song it plays. Their own songs are dealt anew whenever
    /// the app starts, and the day after a heart it was another one.
    func keepSongs(of loved: [PostSpec]) {
        guard let own = musicLibrary?.personalTracks.map(\.id), !own.isEmpty else { return }
        // This belongs to the reader's small file, not to the index.
        let indexNeededSaving = indexNeedsSaving
        defer { indexNeedsSaving = indexNeededSaving }
        for post in loved where persisted.preferences.otherSongs[post.id] == nil {
            guard names(of: post).allSatisfy({ persisted.preferences.otherSongs[$0] == nil }),
                  let song = song(for: post, in: posts), own.contains(song.id)
            else { continue }
            persisted.preferences.otherSongs[post.id] = [song.id]
            saveReaderSoon()
        }
    }

    /// The songs the reader brought are dealt over the whole feed. A post keeps the
    /// one it got while the app is open, however the feed grows around it.
    private func ownSong(for post: PostSpec, in library: MusicLibrary) -> String? {
        let own = library.personalTracks.map(\.id)
        guard !own.isEmpty else { return nil }
        let unwanted = unwantedSongs
        let wanted = own.filter { !unwanted.contains($0) }
        let songs = wanted.isEmpty ? own : wanted
        if let dealt = dealtSongs[post.id], songs.contains(dealt) { return dealt }
        var feed = persisted.feedState.queue.map(\.id)
        if !feed.contains(post.id) { feed.append(post.id) }
        dealtSongs = MusicSequencePlanner.deal(songs, over: feed, keeping: dealtSongs)
        return dealtSongs[post.id]
    }

    /// The song of this post is not what the reader wants to hear with it. The next
    /// one is like it, and none that a post beside it plays.
    func playAnotherSong(for post: PostSpec) {
        guard let library = musicLibrary, let current = song(for: post, in: posts)
        else { return }
        // This belongs to the reader's small file, not to the index.
        let indexNeededSaving = indexNeedsSaving
        var heard = persisted.preferences.otherSongs[post.id] ?? [current.id]
        let place = posts.firstIndex { $0.id == post.id }
        let beside = place.map { place in
            posts[max(0, place - 3)..<min(posts.count, place + 4)]
                .filter { $0.id != post.id }.compactMap { song(for: $0)?.id }
        } ?? []
        var next = library.another(
            than: current.id, avoiding: unwantedSongs.union(heard).union(beside)
        ) ?? library.another(than: current.id, avoiding: Set(heard))
        if next == nil {
            // Every song has been heard here, so it begins again.
            heard = [current.id]
            next = library.another(than: current.id, avoiding: [])
        }
        guard let next else { return }
        persisted.preferences.otherSongs[post.id] = heard + [next.id]
        indexNeedsSaving = indexNeededSaving
        saveReaderSoon()
        playback.transitionMusic(to: next.url)
    }

    /// Sent away from two posts. Once may be the post, twice is the song.
    private var unwantedSongs: Set<String> {
        var times: [String: Int] = [:]
        for songs in persisted.preferences.otherSongs.values {
            for id in Set(songs.dropLast()) { times[id, default: 0] += 1 }
        }
        return Set(times.lazy.filter { $0.value > 1 }.map(\.key))
    }

    /// The songs a new feed is made with, never too few to go round.
    var wantedTracks: [MusicTrack] {
        let all = musicLibrary?.tracks ?? []
        let unwanted = unwantedSongs
        let wanted = all.filter { !unwanted.contains($0.id) }
        return wanted.count >= min(12, all.count) ? wanted : all
    }
}

/// The reader's own songs: the audio files in Replay's Music folder, which can
/// be put there from Settings or with the Files app.
extension AppModel {
    /// Looks in the folder again, so that a song which has just been added
    /// plays without closing the app. The posts ahead are dealt again then, or all of
    /// them would keep the few songs there were.
    @discardableResult
    func refreshPersonalSongs() -> [PersonalMusicTrack] {
        let known = Set(musicLibrary?.personalTracks.map(\.id) ?? [])
        musicLibrary?.personalTracks = MusicLibrary.loadPersonalTracks()
        let songs = musicLibrary?.personalTracks ?? []
        if songs.contains(where: { !known.contains($0.id) }) {
            let here = posts.firstIndex { $0.id == onScreenPostID }
            let read = Set(posts.prefix(here.map { $0 + 1 } ?? 0).map(\.id))
            dealtSongs = dealtSongs.filter { read.contains($0.key) }
        }
        measureOwnSongs()
        return songs
    }

    /// Asked whenever a page wants its song, so that what a hot phone put off goes on.
    /// Never while somebody waits for their first feed.
    private func measureOwnSongs() {
        guard showsTheFeed, !isMakingFirstChapter,
              let songs = musicLibrary?.personalTracks.map(\.url) else { return }
        Task.detached(priority: .utility) { await OwnSongNumbers.shared.measure(songs) }
    }

    /// Copies what was picked. Returns what could not be added, or nil.
    func addPersonalSongs(_ files: [URL]) async -> SongTrouble? {
        let trouble = await MusicLibrary.addPersonalTracks(files)
        refreshPersonalSongs()
        return trouble
    }

    func removePersonalSong(_ song: PersonalMusicTrack) {
        try? FileManager.default.removeItem(at: song.url)
        refreshPersonalSongs()
    }
}

/// Why some of the picked files are not among the songs now.
enum SongTrouble: Equatable {
    /// Protected against copying, damaged, or gone meanwhile.
    case unplayable(count: Int)
    case noRoom

    var words: (title: String, message: String) {
        switch self {
        case let .unplayable(count):
            (
                count == 1 ? "Couldn’t add this song" : "Couldn’t add \(count.formatted()) songs",
                "\(count == 1 ? "The file" : "The files") may be protected against copying, or damaged."
            )
        case .noRoom:
            ("Couldn’t add every song", "Storage is almost full. Free up some space, then try again.")
        }
    }
}
