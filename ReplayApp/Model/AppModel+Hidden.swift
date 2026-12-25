import Foundation

/// One thing the reader took out of the feed, as Settings lists it.
struct HiddenItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let date: Date
    /// The date in the words the story itself had.
    let dateText: String
    let assetIDs: [String]
    /// A hidden story, as opposed to photos that are never to be shown.
    let isStory: Bool
}

/// PLACEHOLDER. The list and its two actions belong to the hide and undo work;
/// its version of this file replaces this one whole.
extension AppModel {
    var hiddenItems: [HiddenItem] { [] }
    func showAgain(_ item: HiddenItem) {}
    func showAllHiddenAgain() {}
}
