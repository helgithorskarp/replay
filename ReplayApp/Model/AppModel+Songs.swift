import Foundation
import Observation
import ReplayCore

/// What plays with a post.
extension AppModel {
    /// The song that is reaching the reader now.
    var songHeard: FeedSong? {
        playback.songHeard.flatMap { musicLibrary?.song(at: $0) }
    }

    /// The songs that can be played: not one of the reader's own that would not open.
    private var songs: MusicLibrary? {
        var library = musicLibrary
        library?.unplayable = playback.unplayableSongs
        return library
    }

    /// The reader's choice for this post, else one of the reader's own songs, else
    /// the one the feed gave it. `PostSpec.trackID` always holds the last, so own
    /// files never enter the feed's state. No music is part of what is shared.
    func song(for post: PostSpec) -> FeedSong? {
        guard let library = songs else { return nil }
        if let chosen = choice(for: post, in: library) { return chosen.song }
        let sentAway = sentAwayForOneThatIsGone(from: post, in: library)
        let unwanted = unwantedSongs.union(sentAway)
        if let own = ownSong(for: post, in: library) {
            let song = library.song(id: own)
            guard song == nil || sentAway.contains(own) else { return song }
            return library.another(than: own, avoiding: unwanted) ?? song
                ?? library.another(than: own, avoiding: [])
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

    /// The song of the page in front, which stands among others. Turning the page has to
    /// be heard, so a post whose song the one before it plays already gets another. Loved
    /// is in the order of the hearts, and a feed moves up where a post has left.
    func song(for post: PostSpec, in row: [PostSpec]) -> FeedSong? {
        measureOwnSongs()
        let song = song(of: post, among: row)
        playback.songOfThePage = { [weak self] in
            let song = self?.song(of: post, among: row)?.url
            self?.playback.songAskedFor = song.map { (post.id, $0) }
            return song
        }
        playback.songAskedFor = (song?.url).map { (post.id, $0) }
        return song
    }

    /// The page in front keeps the song it plays for as long as that can be played, also
    /// when the songs would be dealt otherwise by now. Only their own come before the app's.
    private func songInFront(in library: MusicLibrary) -> (post: String, song: FeedSong)? {
        guard let front = playback.songInFront, let song = library.song(at: front.song),
              library.ownSongs.isEmpty || MusicLibrary.isOwn(song.id)
        else { return nil }
        return (front.post, song)
    }

    private func song(of post: PostSpec, among row: [PostSpec]) -> FeedSong? {
        guard let library = songs,
              let place = row.firstIndex(where: { $0.id == post.id })
        else { return song(for: post) }
        // It matters to the pages beside it, and to none that somebody jumps to.
        let near = row[max(0, place - 1)..<min(row.count, place + 2)].map(\.id)
        let front = songInFront(in: library).flatMap { near.contains($0.post) ? $0 : nil }
        if let front, front.post == post.id { return front.song }
        let unwanted = unwantedSongs
        func given(_ at: Int) -> FeedSong? {
            row[at].id == front?.post ? front?.song : song(for: row[at])
        }
        func id(_ at: Int) -> String? {
            row.indices.contains(at) ? given(at)?.id : nil
        }
        // What plays in front stays as well.
        func isAskedFor(_ at: Int) -> Bool {
            row.indices.contains(at) && (row[at].id == front?.post
                || choice(for: row[at], in: library)?.wasAskedFor == true)
        }
        let own = library.ownSongs.count
        if (own == 0 ? library.tracks.count : own) < 3 {
            // Two songs take turns, counted from a post that somebody asked another for.
            let from = (place..<row.count).first(where: isAskedFor)
                ?? (0..<place).last(where: isAskedFor) ?? 0
            let song = given(from)
            guard let song, (from - place) % 2 != 0 else { return song }
            return library.another(than: song.id, avoiding: []) ?? song
        }
        // What somebody asked for stays, and the post before it gives way.
        func givesWay(_ at: Int) -> Bool {
            isAskedFor(at + 1) && !isAskedFor(at) && id(at) == id(at + 1)
        }
        // Another song is never the one of the next post. Then only the posts right
        // before this one that share its song matter.
        var start = place
        while start > 0, givesWay(start) || id(start - 1) == id(start) { start -= 1 }
        var played: FeedSong?
        for at in start...place {
            guard let own = given(at),
                  givesWay(at) || own.id == played?.id && !isAskedFor(at)
            else {
                played = given(at)
                continue
            }
            let beside = Set([own.id, played?.id, id(at + 1)].compactMap(\.self))
                .union(sentAwayForOneThatIsGone(from: row[at], in: library))
            played = library.another(than: own.id, avoiding: beside.union(unwanted))
                ?? library.another(than: own.id, avoiding: beside)
                ?? library.another(than: own.id, avoiding: [])
                ?? own
        }
        return played
    }

    /// The song chosen for this post, if it is still there. A heart keeps one as well, and
    /// that was not asked for.
    private func choice(
        for post: PostSpec, in library: MusicLibrary
    ) -> (song: FeedSong, wasAskedFor: Bool)? {
        for id in names(of: post) {
            let heard = heard(under: id, in: library)
            if let song = heard.last.flatMap({ library.song(id: $0) }) {
                return (song, heard.count > 1)
            }
        }
        return nil
    }

    /// The songs heard under this name, the chosen one last. Where the reader has brought
    /// songs, those of the app count no more, and the other way round.
    private func heard(under id: String, in library: MusicLibrary) -> [String] {
        let isOwn = !library.ownSongs.isEmpty
        return (persisted.preferences.otherSongs[id] ?? [])
            .filter { MusicLibrary.isOwn($0) == isOwn }
    }

    /// The song chosen for this post has left the app, or its file is gone. That brings
    /// back none that was sent away on the way to it.
    private func sentAwayForOneThatIsGone(
        from post: PostSpec, in library: MusicLibrary
    ) -> Set<String> {
        names(of: post).reduce(into: []) { sent, id in
            let heard = heard(under: id, in: library)
            guard let chosen = heard.last, library.song(id: chosen) == nil else { return }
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
        guard let library = songs, !library.ownSongs.isEmpty else { return }
        // This belongs to the reader's small file, not to the index.
        let indexNeededSaving = indexNeedsSaving
        defer { indexNeedsSaving = indexNeededSaving }
        for post in loved {
            guard names(of: post).allSatisfy({ heard(under: $0, in: library).isEmpty }),
                  let song = song(of: post, among: posts), MusicLibrary.isOwn(song.id)
            else { continue }
            persisted.preferences.otherSongs[post.id, default: []].append(song.id)
            saveReaderSoon()
        }
    }

    /// The songs the reader brought are dealt over the whole feed. A post keeps the
    /// one it got while the app is open, however the feed grows around it.
    private func ownSong(for post: PostSpec, in library: MusicLibrary) -> String? {
        let own = library.personalTracks.map(\.id)
        guard !library.ownSongs.isEmpty else { return nil }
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
        guard let library = songs, let current = song(of: post, among: posts)
        else { return }
        // This belongs to the reader's small file, not to the index.
        let indexNeededSaving = indexNeedsSaving
        let before = heard(under: post.id, in: library)
        var heard = before.isEmpty ? [current.id] : before
        let place = posts.firstIndex { $0.id == post.id }
        func beside(_ reach: Int) -> Set<String> {
            guard let place else { return [] }
            return Set(posts[max(0, place - reach)..<min(posts.count, place + reach + 1)]
                .filter { $0.id != post.id }.compactMap { song(for: $0)?.id })
        }
        var next = library.another(
            than: current.id, avoiding: unwantedSongs.union(heard).union(beside(3))
        ) ?? library.another(than: current.id, avoiding: beside(1).union(heard))
            ?? library.another(than: current.id, avoiding: Set(heard))
        if next == nil {
            // Every song has been heard here, so it begins again.
            heard = heard[0] == current.id ? [current.id] : [heard[0], current.id]
            next = library.another(than: current.id, avoiding: Set(heard))
                ?? library.another(than: current.id, avoiding: [])
        }
        guard let next else { return }
        let others = (persisted.preferences.otherSongs[post.id] ?? [])
            .filter { MusicLibrary.isOwn($0) != MusicLibrary.isOwn(next.id) }
        persisted.preferences.otherSongs[post.id] = others + heard + [next.id]
        indexNeedsSaving = indexNeededSaving
        saveReaderSoon()
        playback.songAskedFor = (post.id, next.url)
        playback.transitionMusic(to: next.url)
    }

    /// Sent away from two posts. Once may be the post, twice is the song. Only what the
    /// post played counts, and not what was passed by on the way to another.
    private var unwantedSongs: Set<String> {
        var times: [String: Int] = [:]
        for songs in persisted.preferences.otherSongs.values {
            for isOwn in [true, false] {
                guard let first = songs.first(where: { MusicLibrary.isOwn($0) == isOwn }),
                      first != songs.last(where: { MusicLibrary.isOwn($0) == isOwn })
                else { continue }
                times[first, default: 0] += 1
            }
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
        if Set(songs.map(\.id)) != known { playback.songsMayHaveChanged() }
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
        let adding = SongsBeingAdded.shared
        adding.isAdding = true
        let trouble = await MusicLibrary.addPersonalTracks(files)
        refreshPersonalSongs()
        adding.trouble = trouble
        adding.isAdding = false
        return trouble
    }

    func removePersonalSong(_ song: PersonalMusicTrack) {
        try? FileManager.default.removeItem(at: song.url)
        refreshPersonalSongs()
    }
}

/// Songs on their way into the folder, and what went wrong. It goes on while the page it
/// was begun on is closed, and that page finds it here when it is opened again.
@MainActor
@Observable
final class SongsBeingAdded {
    static let shared = SongsBeingAdded()
    fileprivate(set) var isAdding = false
    var trouble: SongTrouble?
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
