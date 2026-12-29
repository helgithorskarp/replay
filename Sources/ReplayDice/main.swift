import Foundation
import ReplayCore

// Makes random libraries, gives each one a random life and says what broke.
//
//   replay-dice <first seed> <how many> [steps] [plain|odd|absurd] [most photographs]
//
// Every seed is a library of its own and gives the same one every time. The
// seed in hand is written to REPLAY_DICE_AT, so that a crash has a name, and
// REPLAY_DICE_FEEDS takes a line per feed, to compare one run with another.
// With REPLAY_DICE_LOOKS the photographs of an occasion are good or bad in the
// eyes of the shipped heads, and one library in four was picked by hand.

let arguments = CommandLine.arguments
let first = arguments.count > 1 ? UInt64(arguments[1]) ?? 1 : 1
let count = arguments.count > 2 ? UInt64(arguments[2]) ?? 100 : 100
let steps = arguments.count > 3 ? Int(arguments[3]) ?? 6 : 6
let only: Strangeness? = arguments.count > 4
    ? ["plain": .plain, "odd": .odd, "absurd": .absurd][arguments[4]] : nil
let most = arguments.count > 5 ? Int(arguments[5]) ?? 3000 : 3000
let environment = ProcessInfo.processInfo.environment

let world: World = {
    let probe = ShippedInputs.junkProbe(environment: environment)
    let interest = ShippedInputs.interestHead(environment: environment)
    let places = ShippedInputs.placeNames(environment: environment)
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: "Music/manifest.json")),
          let songs = try? MusicManifest.decode(data).tracks, probe.value != nil, places.value != nil
    else { fatalError("run it from the root of the repository") }
    var world = World(
        configuration: TunedProfile.configuration(probe: probe.value, interest: interest.value),
        places: places.value, songs: songs
    )
    if environment["REPLAY_DICE_LOOKS"] != nil, let junk = probe.value, let worth = interest.value {
        let way = zip(worth.weights, junk.weights).prefix(768).map { 0.48 * $0 - 0.42 * $1 }
        let steepness = way.reduce(0) { $0 + $1 * $1 }
        world.liking = way.map { $0 / steepness }
    }
    return world
}()

let start = ProcessInfo.processInfo.systemUptime
let limit = Double(environment["REPLAY_DICE_SECONDS"] ?? "") ?? .infinity
var kinds: [String: (count: Int, seeds: Set<UInt64>, first: String)] = [:]
var slow: [(Double, Int, UInt64)] = []
var feeds = ""
var done: UInt64 = 0, photographs = 0, posts = 0, empty = 0
for seed in first..<(first + count) {
    guard ProcessInfo.processInfo.systemUptime - start < limit else { break }
    if let at = environment["REPLAY_DICE_AT"] {
        try? "\(seed)".write(toFile: at, atomically: false, encoding: .utf8)
    }
    let strangeness = only ?? (seed % 10 < 6 ? .plain : seed % 10 < 9 ? .odd : .absurd)
    // Every fifth library is larger than its feed may be. Few people have one that is.
    var its = world
    if seed % 5 == 4 { its.configuration.maximumFeedPosts = 8 + Int(seed / 5 % 60) }
    var life = Life(seed: seed, strangeness: strangeness, atMost: most, world: its)
    let verbose = environment["REPLAY_DICE_VERBOSE"] != nil
    if seed % 3 == 0 { life.openEarly() }
    life.begin()
    photographs += life.library.assets.count
    posts += life.state.queue.count
    if life.state.queue.isEmpty { empty += 1 }
    feeds += "\(seed) " + life.state.queue.map { "\($0.id)=\($0.orderedAssetIDs.joined(separator: "+"))=\($0.headline)|\($0.subhead)|\($0.trackID)" }.joined(separator: " ") + "\n"
    for _ in 0..<steps { life.step() }
    feeds += "\(seed) after " + life.state.queue.map { "\($0.id)=\($0.trackID)" }.joined(separator: " ") + "\n"
    done += 1
    slow.append((life.slowest.seconds, life.slowest.photographs, seed))
    for failure in life.checks.failures {
        if verbose { print("\(seed) \(failure)") }
        let kind = String(failure.prefix { $0 != ":" })
        var known = kinds[kind] ?? (0, [], "\(seed) \(strangeness) \(failure)")
        known.count += 1
        known.seeds.insert(seed)
        kinds[kind] = known
    }
}
if let path = environment["REPLAY_DICE_FEEDS"] {
    try? feeds.write(toFile: path, atomically: true, encoding: .utf8)
}
print("\(done) libraries from seed \(first), \(photographs) photographs, \(posts) posts, \(empty) without a feed,"
    + " \(Int(ProcessInfo.processInfo.systemUptime - start)) s")
for (seconds, size, seed) in slow.sorted(by: { $0.0 > $1.0 }).prefix(3) {
    print(String(format: "  slowest ranking %.2f s for %d photographs, seed %llu", seconds, size, seed))
}
for (kind, found) in kinds.sorted(by: { $0.value.seeds.count > $1.value.seeds.count }) {
    print("FAILED \(kind): \(found.count) times in \(found.seeds.count) libraries,"
        + " such as \(found.seeds.sorted().prefix(5))\n    \(found.first.prefix(700))")
}
