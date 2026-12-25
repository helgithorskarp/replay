import SwiftUI

/// A `GeometryReader` that makes its content on the main thread.
///
/// SwiftUI may ask a `GeometryReader` for its content on its drawing thread while
/// something on the page moves: in iOS 26 the rule that does so is marked as free
/// to run there. A closure written in a view belongs to the main actor, and Swift
/// ends the app when one is called anywhere else. So what is handed over here
/// belongs to nobody and only makes a small view, whose body SwiftUI always asks
/// for on the main thread. Use this wherever a page needs to know its room.
struct RoomReader<Content: View>: View {
    @ViewBuilder let content: @MainActor (GeometryProxy) -> Content

    var body: some View { Self.reader(of: content) }

    /// Of no actor, and so is the closure in it.
    nonisolated static func reader(
        of content: @escaping @MainActor (GeometryProxy) -> Content
    ) -> GeometryReader<InRoom<Content>> {
        GeometryReader { InRoom(room: $0, content: content) }
    }
}

struct InRoom<Content: View>: View {
    nonisolated(unsafe) private let room: GeometryProxy
    private let content: @MainActor (GeometryProxy) -> Content

    nonisolated init(
        room: GeometryProxy, content: @escaping @MainActor (GeometryProxy) -> Content
    ) {
        self.room = room
        self.content = content
    }

    var body: some View { content(room) }
}
