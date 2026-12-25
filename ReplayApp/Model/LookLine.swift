/// The photographs waiting to be looked at, in the order they matter in.
///
/// The order is not known when a first feed begins: the first arrangement says
/// which days it will open with, and what is left of those goes in front.
@MainActor
final class LookLine {
    private var ids: [String]
    private var position = 0
    private var given: Set<String> = []
    /// Nothing more will be looked at, here at least.
    private(set) var isClosed = false

    init(_ ids: [String]) { self.ids = ids }

    var isEmpty: Bool { isClosed || position >= ids.count }
    var count: Int { isClosed ? 0 : ids.count - position }

    func next() -> String? {
        guard !isEmpty else { return nil }
        defer { position += 1 }
        return ids[position]
    }

    /// The next few, so that their pixels can be fetched in time.
    func upcoming(_ count: Int) -> ArraySlice<String> {
        isEmpty ? [] : ids[position..<min(ids.count, position + count)]
    }

    /// Those already given out are being looked at, and are not given out again.
    func putFirst(_ urgent: [String]) {
        guard !urgent.isEmpty, !isClosed else { return }
        given.formUnion(ids[..<position])
        let first = urgent.filter { !given.contains($0) }
        let moved = Set(first)
        ids = first + ids[position...].filter { !moved.contains($0) }
        position = 0
    }

    func close() { isClosed = true }
}
