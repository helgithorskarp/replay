import Foundation

/// A family that covers its hair, turns away or is photographed from behind gets the
/// feed everybody gets.
///
/// Much of this package takes a found face for company: which days are worth a post,
/// how many takes are kept, what may open one. In such a library Vision finds no face
/// and still says `people`, and the days would count as clutter. So the library is
/// asked first. In fifteen libraries that show their faces at most a fifth of the
/// pictures with people had none; in the one that does not, 96 of 100. Between the two
/// nothing was seen, and a library that shows its faces is arranged as it always was.
enum FacesThatDoNotShow {
    /// From here up the word means somebody; from 0.4 to 0.5 most were pages and things.
    static let peopleBar = 0.5
    /// Fewer pictures, or fewer days, are one afternoon seen from behind.
    static let fewestPictures = 20
    static let fewestDays = 5

    /// Somebody is in it, and not on a page, a screen or a slide.
    static func showsPeople(
        _ signal: VisionSignals, configuration: TuningConfiguration
    ) -> Bool {
        !signal.isUtility
            && signal.sceneLabels.contains {
                $0.label == "people" && $0.confidence >= peopleBar
            }
            && !signal.sceneLabels.contains {
                guard $0.confidence >= pageBar else { return false }
                let label = CoreDedupePolicy.normalizedLabel($0.label)
                return CoreDedupePolicy.documentFamilyLabels.contains(label)
                    || CoreDedupePolicy.screenFamilyLabels.contains(label)
            }
            && CoreDedupePolicy.junkAttribution(signal, configuration: configuration) == nil
    }
    /// The loosest bar a page is recognised by (`EventWorthiness.isDocumentationScene`).
    static let pageBar = 0.18

    /// Whether most photographs of people show no face, and so do most of the days
    /// with people: forty takes of one afternoon are one day.
    static func areTheRule(
        in assets: [AssetRecord], signals: [String: VisionSignals],
        configuration: TuningConfiguration
    ) -> Bool {
        guard !RuleSwitches.isDisabled("people.standIn") else { return false }
        var pictures = 0, faceless = 0
        var days: [Int: (pictures: Int, faceless: Int)] = [:]
        for asset in assets where asset.mediaType != .video {
            guard let signal = signals[asset.stableID],
                  showsPeople(signal, configuration: configuration) else { continue }
            let day = Int((asset.creationDate.timeIntervalSince1970 / 86_400).rounded(.down))
            let isFaceless = signal.faceRects.isEmpty ? 1 : 0
            pictures += 1
            faceless += isFaceless
            days[day, default: (0, 0)].pictures += 1
            days[day, default: (0, 0)].faceless += isFaceless
        }
        return pictures >= fewestPictures && faceless * 2 > pictures
            && days.count >= fewestDays
            && days.values.count { $0.faceless * 2 > $0.pictures } * 2 > days.count
    }

    /// One person each, however many there are: outlines are measured only of pictures
    /// about to be shown, and a number that came with them would change what is up.
    static func counted(
        _ signal: VisionSignals, configuration: TuningConfiguration
    ) -> VisionSignals {
        guard signal.faceRects.isEmpty, showsPeople(signal, configuration: configuration)
        else { return signal }
        var signal = signal
        signal.peopleWithoutAFace = 1
        return signal
    }
}
