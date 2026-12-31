import Foundation
import ReplayCore
import simd

/// The light a post stands in on the earth, and what else the reader has from
/// there. "There" is what the light is: about half an hour's drive around it.
struct PlaceLight: Sendable {
    /// Where the light is drawn, which is the middle of its photographs and not
    /// where any one of them was taken.
    let latitude: Double
    let longitude: Double
    /// Every light of the library. The one place in it is this light.
    let survey: LibrarySurvey
    let sorted: GlobeLights
    /// "214 photos and videos, 2019 to 2025".
    let words: String

    /// In radii of the earth: about five kilometres, which is a town.
    private static let town: Float = 0.0008

    /// `photograph` is one of `records`. The light reaches further than most names
    /// do, and then the words say so: its photographs are only called the town's
    /// when all of them were taken there and none from there is in another light.
    init?(
        of photograph: String, among records: [AssetRecord], isWhole: Bool, isTown: Bool
    ) {
        let located = records.filter { $0.coordinate.map(ReplayGeography.isValid) == true }
        guard let index = located.firstIndex(where: { $0.stableID == photograph })
        else { return nil }
        var survey = LibrarySurvey()
        survey.lights = located.map {
            GlobePainter.place(
                latitude: $0.coordinate?.latitude ?? 0, longitude: $0.coordinate?.longitude ?? 0
            )
        }
        sorted = GlobeLights(survey.lights)
        let light = sorted.light(ofPhotograph: index)
        latitude = Double(asin(min(1, max(-1, light.place.y)))) * 180 / .pi
        longitude = Double(atan2(light.place.x, light.place.z)) * 180 / .pi
        survey.places = [.init(latitude: latitude, longitude: longitude, weight: 1)]
        self.survey = survey
        let here = survey.lights[index]
        let inTown = survey.lights.indices.filter {
            simd_distance(survey.lights[$0], here) <= Self.town
        }
        words = Self.words(
            for: light.photographs.map { located[$0] }, isWhole: isWhole,
            isTown: isTown && inTown == light.photographs
        )
    }

    /// Says less rather than something that could be wrong: no years while the
    /// library is still being read, and none when a date is missing.
    static func words(for records: [AssetRecord], isWhole: Bool, isTown: Bool) -> String {
        let videos = records.count { $0.mediaType == .video }
        let count = AppModel.counted(photos: records.count - videos, videos: videos)
            + (isTown ? "" : " nearby")
        guard isWhole else { return count }
        let inOrder = records.sorted { $0.creationDate < $1.creationDate }
        guard let first = inOrder.first, let last = inOrder.last,
              !records.contains(where: { MetadataPrefilter.isNoDate($0.creationDate) })
        else { return count }
        let days = SpokenDate.span(
            first.creationDate, last.creationDate, timeZone: first.spokenTimeZone ?? .current
        )
        return "\(count), \(days)"
    }
}

extension AppModel {
    /// The place under a page of a post, and the photographs it is said of: those of the
    /// whole post, or those of the page where that names a town of its own.
    private func place(
        under page: Int, of post: PostSpec
    ) -> (name: String?, photographs: [String], isItsOwn: Bool) {
        let heading = post.caption().place, captions = captions(of: post)
        guard captions.indices.contains(page), captions[page].place != heading
        else { return (heading, post.orderedAssetIDs, false) }
        return (captions[page].place, plannedPages(for: post)[page].assetIDs, true)
    }

    /// The photograph that says where a page of a post is on the earth: the one with most
    /// of the others around it. Nil when the caption names no place.
    func photographOnEarth(of post: PostSpec, page: Int) -> String? {
        let said = place(under: page, of: post)
        guard said.name?.isEmpty == false else { return nil }
        let placed = said.photographs.compactMap { id in
            assetRecord(for: id)?.coordinate.map { (id: id, at: $0) }
        }.filter { ReplayGeography.isValid($0.at) }
        func around(_ here: Coordinate) -> Int {
            placed.count { ReplayGeography.distanceKilometers(from: here, to: $0.at) <= 35 }
        }
        return placed.max { around($0.at) < around($1.at) }?.id
    }

    /// Made beside the feed: it grows with the library.
    func placeLight(of post: PostSpec, page: Int) async -> PlaceLight? {
        guard let photograph = photographOnEarth(of: post, page: page) else { return nil }
        let records = indexedAssets, isWhole = firstPassComplete
        let state = persisted.feedState
        // The photographs of this post are in front of the reader.
        let hidden = state.hiddenAssetIDs
            .union(state.readerChoices.hidden.flatMap(\.assetIDs))
            .subtracting(post.orderedAssetIDs)
        // The heading of a journey names two, and the light is that of one of them. What a
        // page says of its own is always a town.
        let isTown = place(under: page, of: post).isItsOwn
            || post.captionInputs.map { $0.venueName == nil && !$0.placeWasRead && $0.route == nil } ?? false
        return await Task.detached(priority: .userInitiated) {
            PlaceLight(
                of: photograph,
                among: records.filter { record in
                    !hidden.contains(record.stableID)
                        && !state.excludedDateRanges.contains { $0.contains(record.creationDate) }
                },
                isWhole: isWhole, isTown: isTown
            )
        }.value
    }
}
