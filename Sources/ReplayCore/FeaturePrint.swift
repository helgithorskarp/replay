import Foundation

/// A photograph's print the way the file beside the index holds it, two bytes a
/// number, and opened up only while somebody compares it.
///
/// As plain numbers the prints of a hundred thousand photographs took more than a
/// gigabyte while a feed was made, and an iPhone ends an app long before that. This
/// is a window into the file: where the file is mapped it takes no memory at all.
public struct FeaturePrint: Hashable, Sendable, ExpressibleByArrayLiteral {
    let halves: Data

    /// `halves` is little endian `Float16`s, as `SidecarRecords` hands them out.
    public init(halves: Data) { self.halves = halves }

    public init(_ values: [Float]) {
        halves = values.map { Float16($0) }.withUnsafeBytes { Data($0) }
    }

    public init(arrayLiteral values: Float...) { self.init(values) }

    public var count: Int { halves.count / MemoryLayout<Float16>.size }
    public var isEmpty: Bool { count == 0 }

    public var values: [Double] {
        halves.withUnsafeBytes { bytes in
            let count = bytes.count / MemoryLayout<Float16>.size
            return [Double](unsafeUninitializedCapacity: count) { numbers, written in
                let eights = count & ~7
                for at in stride(from: 0, to: eights, by: 8) {
                    UnsafeMutableRawPointer(numbers.baseAddress! + at).storeBytes(
                        of: Self.doubles(Self.eight(bytes.baseAddress!, at)),
                        as: SIMD8<Double>.self
                    )
                }
                for at in eights..<count {
                    numbers[at] = Double(bytes.loadUnaligned(
                        fromByteOffset: at * MemoryLayout<Float16>.size, as: Float16.self
                    ))
                }
                written = count
            }
        }
    }
}

extension FeaturePrint {
    /// A print in as many numbers as the index has room for: the middle of every stretch of
    /// it. Short prints lie as far apart as whole ones.
    public static func short(of values: [Double], count: Int) -> [Double] {
        guard !values.isEmpty, count > 0 else { return [] }
        var middles = Array(repeating: 0.0, count: min(count, values.count))
        var counts = Array(repeating: 0, count: middles.count)
        for (index, value) in values.enumerated() {
            let at = index * middles.count / values.count
            middles[at] += value
            counts[at] += 1
        }
        for at in middles.indices { middles[at] /= Double(counts[at]) }
        let norm = sqrt(middles.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? middles.map { $0 / norm } : middles
    }

    /// The numbers to hold beside a print of `count`: a whole one beside a short one has to be
    /// shortened too. Its first numbers are not its short form, and by them a photograph that
    /// has lost its whole print looks like no other.
    static func fitted(_ values: [Double], to count: Int) -> [Double] {
        count >= 16 && values.count > count && values.count.isMultiple(of: count)
            ? short(of: values, count: count) : values
    }
}

extension FeaturePrint {
    /// Eight of the numbers at once. Written out, because the initializer that takes any kind
    /// of number is not turned into the one instruction that does this.
    @inline(__always)
    private static func eight(_ bytes: UnsafeRawPointer, _ at: Int) -> SIMD8<Float> {
        let halves = bytes.loadUnaligned(fromByteOffset: 2 * at, as: SIMD8<Float16>.self)
        return SIMD8(
            Float(halves[0]), Float(halves[1]), Float(halves[2]), Float(halves[3]),
            Float(halves[4]), Float(halves[5]), Float(halves[6]), Float(halves[7])
        )
    }

    @inline(__always)
    private static func doubles(_ floats: SIMD8<Float>) -> SIMD8<Double> {
        SIMD8(
            Double(floats[0]), Double(floats[1]), Double(floats[2]), Double(floats[3]),
            Double(floats[4]), Double(floats[5]), Double(floats[6]), Double(floats[7])
        )
    }

    @inline(__always)
    private func read<T>(
        with other: FeaturePrint, _ body: (UnsafeRawPointer, UnsafeRawPointer) -> T
    ) -> T {
        halves.withUnsafeBytes { one in
            other.halves.withUnsafeBytes { two in body(one.baseAddress!, two.baseAddress!) }
        }
    }

    /// Whether the squared distance is below the bar, by a sum in small numbers that is off
    /// by less than one in a hundred thousand. Nil where it is too close to the bar to say,
    /// or no number at all: then the long sum has to be done.
    func isClearly(below bar: Double, of other: FeaturePrint, count: Int) -> Bool? {
        guard bar > 0, bar < 1e6, count > 0 else { return nil }
        let above = Float(bar * 1.0001), below = Float(bar * 0.9999)
        return read(with: other) { one, two in
            var sums = SIMD8<Float>.zero
            var at = 0
            while at + 8 <= count {
                let delta = Self.eight(one, at) - Self.eight(two, at)
                sums.addProduct(delta, delta)
                at += 8
                // Two pictures that have nothing to do with each other are told apart early.
                if at & 63 == 0, sums.sum() > above { break }
            }
            var sum = sums.sum()
            if sum > above { return sum.isFinite ? false : nil }
            while at < count {
                let delta = Float(one.loadUnaligned(fromByteOffset: 2 * at, as: Float16.self))
                    - Float(two.loadUnaligned(fromByteOffset: 2 * at, as: Float16.self))
                sum += delta * delta
                at += 1
            }
            return sum > above && sum.isFinite ? false : sum < below ? true : nil
        }
    }

    /// The first `count` numbers of both, added up one after the other: in what order is part
    /// of the answer. Nil when it is not below `bar`, or when a number in either is none.
    func squaredDistance(to other: FeaturePrint, count: Int, below bar: Double) -> Double? {
        if isClearly(below: bar, of: other, count: count) == false { return nil }
        return read(with: other) { one, two in
            var sum = 0.0
            var at = 0
            while at + 8 <= count {
                let delta = Self.doubles(Self.eight(one, at)) - Self.doubles(Self.eight(two, at))
                let squares = delta * delta
                sum += squares[0]
                sum += squares[1]
                sum += squares[2]
                sum += squares[3]
                sum += squares[4]
                sum += squares[5]
                sum += squares[6]
                sum += squares[7]
                at += 8
            }
            while at < count {
                let delta = Double(one.loadUnaligned(fromByteOffset: 2 * at, as: Float16.self))
                    - Double(two.loadUnaligned(fromByteOffset: 2 * at, as: Float16.self))
                sum += delta * delta
                at += 1
            }
            return sum < bar ? sum : nil
        }
    }
}

/// What a signal is compared by: the short vector the index keeps, or the whole
/// print while a feed is made. Written down as the list of numbers it is.
enum Look: Hashable, Sendable, Codable {
    case short([Double])
    case whole(FeaturePrint)

    var values: [Double] {
        switch self {
        case let .short(values): values
        case let .whole(print): print.values
        }
    }

    var count: Int {
        switch self {
        case let .short(values): values.count
        case let .whole(print): print.count
        }
    }
    var isEmpty: Bool { count == 0 }

    /// Squared distance against a bar, without opening either up. It is asked in the
    /// innermost loop of the ranking, where the first few numbers settle almost
    /// every pair.
    func isWithin(_ barSquared: Double, of other: Look) -> Bool {
        let count = min(count, other.count)
        guard count >= 16 else { return false }
        if case let .whole(one) = self, case let .whole(two) = other,
           let isBelow = one.isClearly(below: barSquared, of: two, count: count) {
            return isBelow
        }
        return squaredDistance(to: other, below: barSquared) != nil
    }

    /// Nil when there is nothing to compare, or when it is not below `bar`.
    func squaredDistance(to other: Look, below bar: Double = .infinity) -> Double? {
        let count = min(count, other.count)
        guard count > 0 else { return nil }
        func compare(
            _ mine: (Int) -> Double, _ theirs: (Int) -> Double
        ) -> Double? {
            var sum = 0.0
            for at in 0..<count {
                let delta = mine(at) - theirs(at)
                sum += delta * delta
                if sum >= bar { return nil }
            }
            return sum
        }
        guard case let .whole(one) = self, case let .whole(two) = other else {
            let one = FeaturePrint.fitted(values, to: count)
            let two = FeaturePrint.fitted(other.values, to: count)
            return compare({ one[$0] }, { two[$0] })
        }
        return one.squaredDistance(to: two, count: count, below: bar)
    }

    /// As far apart as `ReplayMath.vectorDistance` says, without opening either up.
    func distance(to other: Look) -> Double? {
        // One of them has to be shortened first.
        guard count == other.count else { return ReplayMath.vectorDistance(values, other.values) }
        return squaredDistance(to: other).map(sqrt)
    }

    /// Whether that is below the bar, or on it where `orOnIt`.
    func isNear(_ other: Look, below bar: Double, orOnIt: Bool = false) -> Bool {
        if case let .whole(one) = self, case let .whole(two) = other, count == other.count,
           let isBelow = one.isClearly(below: bar * bar, of: two, count: count) {
            return isBelow
        }
        guard let distance = distance(to: other) else { return false }
        return distance < bar || orOnIt && distance == bar
    }

    init(from decoder: Decoder) throws { self = .short(try [Double](from: decoder)) }
    func encode(to encoder: Encoder) throws { try values.encode(to: encoder) }

    static func == (one: Look, two: Look) -> Bool {
        if case let .whole(a) = one, case let .whole(b) = two { return a == b }
        return one.values == two.values
    }
    func hash(into hasher: inout Hasher) { hasher.combine(values) }
}
