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

    /// One song alone, or none that opens, leaves nothing to change to.
    var canPlayAnotherSong: Bool { (songs?.playable.count ?? 0) > 1 }

    /// The song of a post by itself. No music is part of what is shared.
    func song(for post: PostSpec) -> FeedSong? { song(of: post, among: [post]) }

    /// The page that comes to the front asks for its song. It has it as soon as the player
    /// is told to turn to it.
    func song(for post: PostSpec, in row: [PostSpec]) -> FeedSong? {
        measureOwnSongs()
        let song = song(of: post, among: row)
        if let song { keepInstead(song, for: post) }
        playback.songAskedFor = song.map { (post.id, $0) }
        playback.songOfThePage = { [weak self] in self?.songAgain(for: post, in: row)?.url }
        return song
    }

    private func song(of post: PostSpec, among row: [PostSpec]) -> FeedSong? {
        guard let library = songs else { return nil }
        let (ledger, near) = ledger(around: post, in: row, with: library)
        return ledger.song(of: post.id, in: near).flatMap { library.song(id: $0) }
    }

    /// The song of the page in front would not open, or the songs are others now.
    private func songAgain(for post: PostSpec, in row: [PostSpec]) -> FeedSong? {
        guard let library = songs else { return nil }
        var (ledger, near) = ledger(around: post, in: row, with: library)
        let before = ledger.chosen[post.id]
        guard let song = ledger.again(in: near).flatMap({ library.song(id: $0) }) else { return nil }
        if let songs = ledger.chosen[post.id], songs != before { write(songs, for: post) }
        keepInstead(song, for: post)
        playback.ledger = ledger
        playback.songAskedFor = (post.id, song)
        return song
    }

    /// The ledger, told what it has to know of this post and those near it.
    private func ledger(
        around post: PostSpec, in row: [PostSpec], with library: MusicLibrary
    ) -> (ledger: SongLedger, near: [String]) {
        let place = row.firstIndex { $0.id == post.id }
        let near = place.map { Array(row[max(0, $0 - 3)..<min(row.count, $0 + 4)]) } ?? [post]
        var ledger = playback.ledger
        ledger.playable = library.playable
        ledger.unwanted = unwantedSongs
        ledger.next = { library.another(than: $0, for: $1, avoiding: $2) }
        ledger.chosen = [:]
        ledger.given = [:]
        // The one asked about may be another version than the one in the row.
        for post in near.map({ $0.id == post.id ? post : $0 }) {
            ledger.chosen[post.id] = chosen(for: post, in: library)
            ledger.given[post.id] = given(to: post, in: library)
        }
        return (ledger, near.map(\.id))
    }

    /// One of the reader's own songs, else the one the feed gave it. `PostSpec.trackID`
    /// always holds the last, so own files never enter the feed's state.
    private func given(to post: PostSpec, in library: MusicLibrary) -> String? {
        if let own = ownSong(for: post, in: library) { return own }
        let unwanted = unwantedSongs
        guard unwanted.contains(post.trackID) else { return post.trackID }
        return library.another(than: post.trackID, for: post.id, avoiding: unwanted)
    }

    /// The songs this post has had, the chosen one last. Where the reader has brought songs,
    /// those of the app count no more, and the other way round.
    private func chosen(for post: PostSpec, in library: MusicLibrary) -> [String] {
        let isOwn = !library.ownSongs.isEmpty
        let lists = names(of: post).map { chosen(under: $0, areOwn: isOwn) }
        return lists.first { $0.last.map(library.playable.contains) == true } ?? lists.flatMap(\.self)
    }

    private func chosen(under name: String, areOwn: Bool) -> [String] {
        (persisted.preferences.otherSongs[name] ?? []).filter { MusicLibrary.isOwn($0) == areOwn }
    }

    private func write(_ songs: [String], for post: PostSpec) {
        guard let last = songs.last else { return }
        let areOwn = MusicLibrary.isOwn(last)
        // What was sent away under another name is not sent away twice.
        let songs = chosen(under: post.id, areOwn: areOwn).isEmpty ? songs.suffix(2) : songs[...]
        // This belongs to the reader's small file, not to the index.
        let indexNeededSaving = indexNeedsSaving
        persisted.preferences.otherSongs[post.id] = chosen(under: post.id, areOwn: !areOwn)
            + songs.filter { MusicLibrary.isOwn($0) == areOwn }
        indexNeedsSaving = indexNeededSaving
        saveReaderSoon()
    }

    /// The names a song may have been chosen under. A post made of several goes by the name
    /// of one of them, and a feed made anew tells what they loved under another name than the
    /// heart has.
    private func names(of post: PostSpec) -> [String] {
        guard !persisted.preferences.otherSongs.isEmpty else { return [] }
        return [post.id] + (post.madeOf ?? []).map(\.id)
            + persisted.feedState.readerChoices.loved.map(\.post)
                .filter { post.tellsAll(of: $0, without: wasDeleted) }.map(\.id)
    }

    /// A feed made anew gives the same pictures another name. The song that was chosen for
    /// them goes along, and what was sent away is still sent away from one post and not two.
    func takeSongsAlong(from old: [PostSpec]) {
        let feed = persisted.feedState.queue
        let kept = Set(feed.map(\.id) + persisted.feedState.readerChoices.loved.map(\.id))
        for post in old where !kept.contains(post.id) {
            guard let songs = persisted.preferences.otherSongs[post.id],
                  let new = feed.first(where: { $0.tellsAll(of: post, without: wasDeleted) }),
                  persisted.preferences.otherSongs[new.id] == nil else { continue }
            persisted.preferences.otherSongs[new.id] = songs
            persisted.preferences.otherSongs[post.id] = nil
        }
    }

    /// What somebody loves keeps the song it plays. Their own songs are dealt anew whenever
    /// the app starts, and the day after a heart it was another one.
    func keepSongs(of loved: [PostSpec]) {
        guard let library = songs, !library.ownSongs.isEmpty else { return }
        for post in loved where !hasItsSong(post, in: library) {
            if let song = song(of: post, among: posts) { keep(song, for: post) }
        }
    }

    /// The song a heart kept is gone or would not open. It keeps the one that plays now.
    private func keepInstead(_ song: FeedSong, for post: PostSpec) {
        guard MusicLibrary.isOwn(song.id), isLiked(post), let library = songs,
              !chosen(for: post, in: library).isEmpty, !hasItsSong(post, in: library)
        else { return }
        keep(song, for: post)
    }

    private func hasItsSong(_ post: PostSpec, in library: MusicLibrary) -> Bool {
        chosen(for: post, in: library).last.map(library.playable.contains) == true
    }

    /// What was sent away from this post still is. The song that is gone was not.
    private func keep(_ song: FeedSong, for post: PostSpec) {
        let sentAway = chosen(under: post.id, areOwn: true).dropLast().filter { $0 != song.id }
        write(sentAway + [song.id], for: post)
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

    /// The song of this post is not what the reader wants to hear with it. The next one is
    /// like it.
    func playAnotherSong(for post: PostSpec) {
        guard let library = songs else { return }
        var (ledger, near) = ledger(around: post, in: posts, with: library)
        guard let song = ledger.another(for: post.id, in: near).flatMap({ library.song(id: $0) })
        else { return }
        write(ledger.chosen[post.id] ?? [], for: post)
        playback.ledger = ledger
        playback.songAskedFor = (post.id, song)
        playback.songOfThePage = { [weak self] in
            self.flatMap { $0.songAgain(for: post, in: $0.posts)?.url }
        }
        playback.transitionMusic(to: song.url)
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
        songsAre(MusicLibrary.loadPersonalTracks())
        return musicLibrary?.personalTracks ?? []
    }

    /// Songs come and go in the Files app too. Asked once whenever the app comes back, away
    /// from the main thread. The song of the page in front goes on unless its file is gone.
    func lookForSongsAgain() {
        guard let known = musicLibrary?.personalTracks else { return }
        Task {
            let songs = await Task.detached { MusicLibrary.loadPersonalTracks() }.value
            // Settings may have looked meanwhile, and later than this.
            guard musicLibrary?.personalTracks == known, songs != known else { return }
            let isGone = known.contains { old in
                old.url == playback.songWanted && !songs.contains { $0.id == old.id }
            }
            songsAre(songs, asksAgain: isGone)
            SongsBeingAdded.shared.changesInFiles += 1
        }
    }

    private func songsAre(_ songs: [PersonalMusicTrack], asksAgain: Bool = true) {
        let old = musicLibrary?.personalTracks ?? []
        let known = Set(old.map(\.id))
        musicLibrary?.personalTracks = songs
        let new = songs.filter { !known.contains($0.id) }
        let sizes = Dictionary(old.map { ($0.id, $0.size) }) { first, _ in first }
        let exchanged = songs.filter { known.contains($0.id) && sizes[$0.id] != $0.size }
        if !new.isEmpty {
            let here = posts.firstIndex { $0.id == onScreenPostID }
            let read = Set(posts.prefix(here.map { $0 + 1 } ?? 0).map(\.id))
            dealtSongs = dealtSongs.filter { read.contains($0.key) }
        }
        measureOwnSongs()
        if !new.isEmpty || !exchanged.isEmpty || songs.count != known.count {
            playback.songsHaveChanged(new: (new + exchanged).map(\.url), asksAgain: asksAgain)
        }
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
    /// Counts how often the Files app had changed them.
    fileprivate(set) var changesInFiles = 0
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
