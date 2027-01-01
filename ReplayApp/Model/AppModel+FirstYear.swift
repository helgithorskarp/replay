import Foundation
import ReplayCore

/// How far back the feed goes.
///
/// What was taken before the year the reader chose is left out like any other stretch of
/// time (`FeedState.excludedDateRanges`): it is not ranked, and not read or fetched either.
/// What is known of it already stays in the index, so everything is quickly back.
extension AppModel {
    /// The first moment of the year the feed begins with. Nil when it goes back to the
    /// first photograph.
    var firstYear: Date? {
        excludedDateRanges.last.flatMap { Self.year(after: $0) }
    }

    var firstYearName: String? { firstYear.map { SpokenDate.year($0) } }

    /// The years it could begin with instead, the latest first. The library's own first
    /// year is not one of them: that is the beginning.
    var yearsToBeginWith: [Date] {
        let calendar = SpokenDate.calendar()
        var years: Set<Date> = []
        var year: DateInterval?
        for asset in indexedAssets where !MetadataPrefilter.isNoDate(asset.creationDate) {
            let date = asset.creationDate
            // They stand in the order they were taken in, so this asks once a year.
            if let year, year.start <= date, date < year.end { continue }
            guard date <= .now else { continue }
            year = calendar.dateInterval(of: .year, for: date)
            if let year { years.insert(year.start) }
        }
        if let first = years.min() { years.remove(first) }
        // Its photographs may have been deleted since.
        if let firstYear { years.insert(firstYear) }
        return years.sorted(by: >)
    }

    /// Makes the feed anew, from this year on or from everything there is.
    ///
    /// The old one is retired like a feed that was made by older rules. What the reader
    /// loved, hid and chose stays.
    func begin(with year: Date?) {
        guard year != firstYear else { return }
        persisted.feedState.excludedDateRanges = year.map { [Self.everything(before: $0)] } ?? []
        persisted.feedState.rulesEpoch = nil
        // Thresholds are measured over the photographs a feed is made of.
        calibrationSampleIDs = []
        // The new feed fills the place of what was just hidden, and Undo has none.
        refillTask?.cancel()
        refillIsOwed = false
        justHidden = nil
        lovedShelf = nil
        cancelShare()
        playback.suspendVideoPlayback()
        playback.transitionMusic(to: nil)
        if persisted.checkpoint.lastCompletedAt == nil {
            forgetRetiredDraft()
            // The page of the old feed that this launch was to open on can be in the new one.
            openVisit()
        }
        phase = .indexing
        saveReaderSoon()
        writeDownThatAFeedIsOwed()
        guard isIndexing else { return launchIndex(reason: .exclusionsChanged) }
        // What runs is making the old feed. It stops where it can, and this comes next.
        retainPendingIndexReason(.exclusionsChanged)
        indexTask?.cancel()
    }

    /// The pass that makes it can wait for a photo library that never answers. It is given
    /// up then, and whoever comes back to the app has to know that there is still a feed to
    /// be made. Not written down at once: a pass that finds it there arranges everything
    /// twice.
    private func writeDownThatAFeedIsOwed() {
        startPassWatchdogIfNeeded()
        Task { [weak self] in
            try? await Task.sleep(for: Self.libraryAnswersWithin)
            guard let self, phase == .indexing,
                  !passHasReadTheLibrary || pendingIndexReason != nil,
                  PipelineRules.retiresQueue(persisted.feedState) else { return }
            persisted.checkpoint.hasDeferredLibraryChange = true
        }
    }

    /// Shorter than a pass has before it is given up. A test does not wait so long.
    static var libraryAnswersWithin = Duration.seconds(60)

    // MARK: What it is made of

    /// The photographs and videos the feed is made of.
    var library: [AssetRecord] {
        excludedDateRanges.isEmpty ? indexedAssets : indexedAssets.filter { !isLeftOut($0) }
    }

    /// How many those are. Settings asks often, and a library can be very large.
    var librarySize: Int {
        excludedDateRanges.isEmpty ? indexedAssets.count : indexedAssets.count { !isLeftOut($0) }
    }

    func isLeftOut(_ asset: AssetRecord) -> Bool {
        persisted.feedState.excludedDateRanges.contains { $0.contains(asset.creationDate) }
    }

    func isLeftOut(_ id: String) -> Bool {
        !persisted.feedState.excludedDateRanges.isEmpty
            && assetsByStableID[id].map(isLeftOut) == true
    }

    // MARK: The year and what is left out for it

    /// In whole seconds, so that it is the same after it has been saved.
    nonisolated static func everything(before year: Date) -> DateRange {
        DateRange(start: .distantPast, end: year.addingTimeInterval(-1))
    }

    /// Two days after it ends it is that year in every time zone, wherever it was chosen.
    nonisolated static func year(
        after range: DateRange, calendar: Calendar = SpokenDate.calendar()
    ) -> Date? {
        calendar.dateInterval(of: .year, for: range.end.addingTimeInterval(2 * 86_400))?.start
    }
}
