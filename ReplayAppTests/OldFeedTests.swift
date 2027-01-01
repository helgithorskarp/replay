#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// Somebody has used an older version for a while and gets this one.
///
///     REPLAY_LIBRARY=<folder> REPLAY_OLD_FEEDS=<folder> REPLAY_OLD_OUT=<file>
///
/// Every folder in `REPLAY_OLD_FEEDS` is what an older version had saved after somebody
/// had read, loved and hidden with it, and `facts.json` says what they did. This app is
/// opened over a copy of it.
@MainActor
final class OldFeedTests: XCTestCase {
    private struct Facts: Decodable {
        struct Post: Decodable {
            var id: String
            var photographs: [String]
        }

        var epoch: Int
        /// The page they were on.
        var place: String
        var queue: [Post]
        var loved: [[String]]
        var hidden: [[String]]
        var never: [[String]]
        /// Photographs that this version knows better about.
        var condemned: [String]
        /// Hidden by a version that wrote down nothing but the photographs.
        var neverWithoutAPost: [String]?
    }

    func testAnUpdateOverAnOldFeed() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let library = PretendPhone.libraryFolder,
              let old = environment["REPLAY_OLD_FEEDS"].map({ URL(filePath: $0) }),
              let out = environment["REPLAY_OLD_OUT"].map({ URL(filePath: $0) })
        else { throw XCTSkip("only when somebody asks for it") }
        let world = try DiceWorld(folder: library)
        defer {
            PretendPhone.removeLibraryFile()
            DeferredFetchGate.shared.pretended = nil
        }
        let states = try FileManager.default.contentsOfDirectory(
            at: old, includingPropertiesForKeys: nil
        ).filter { FileManager.default.fileExists(atPath: $0.appending(path: "facts.json").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThanOrEqual(states.count, 3, "not enough old versions")
        var lines: [String] = []
        for state in states {
            let faults = try await update(state, world: world)
            lines += faults.isEmpty
                ? ["ok \(state.lastPathComponent)"]
                : faults.map { "FAULT \(state.lastPathComponent): \($0)" }
            lines.append("   \(state.lastPathComponent): \(told)")
            for fault in faults { XCTFail("\(state.lastPathComponent): \(fault)") }
            try lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
        }
    }

    private var told = ""

    private func update(_ state: URL, world: DiceWorld) async throws -> [String] {
        let facts = try JSONDecoder().decode(
            Facts.self, from: Data(contentsOf: state.appending(path: "facts.json"))
        )
        var faults: [String] = []
        PretendPhone.forgetDefaults()
        let phone = try PretendPhone(savedIn: state)
        phone.inLibrary = Set(world.records.map(\.stableID))
        phone.network(wifi: true, charging: false)
        phone.writeLibrary()
        UserDefaults.standard.set(facts.place, forKey: AppModel.resumePostIDDefaultsKey)
        phone.pass(hours: 0.1)

        let isMadeAnew = facts.epoch != PipelineRules.epoch
        let mark = Self.linesOfTheTrace().count
        let began = ContinuousClock.now
        await phone.open()
        let opened = Int((ContinuousClock.now - began) / .milliseconds(1))
        let openedAtOnce = phone.model.phase == .ready
        let place = phone.page
        if !isMadeAnew {
            if !openedAtOnce { faults.append("the feed is not there when the app opens") }
            if place != facts.place {
                faults.append("the reader's place is lost: on post"
                    + " \((phone.posts.firstIndex { $0.id == place } ?? -1) + 1), was on"
                    + " \((facts.queue.firstIndex { $0.id == facts.place } ?? -1) + 1)")
            }
        }
        if !(await phone.rest(within: 60)) { faults.append("it never comes to rest") }

        faults += whatTheReaderDid(facts, phone, world)
        let after = phone.model.persisted.feedState.queue
        if !isMadeAnew { faults += theFeed(facts, after) }
        if after.count < facts.queue.count * 3 / 4 {
            faults.append("the feed is shorter: \(after.count) posts, were \(facts.queue.count)")
        }

        // Nobody looks at the whole library again for an update.
        let trace = Self.linesOfTheTrace().dropFirst(mark)
        func sum(_ event: String, _ field: String) -> Int {
            trace.filter { $0["e"] as? String == event }
                .reduce(0) { $0 + Int($1[field] as? Double ?? 0) }
        }
        let again = sum("catchup.done", "read") + sum("migration.rescore", "count")
        if again * 20 > world.records.count {
            faults.append("\(again) of \(world.records.count) photographs are looked at again")
        }

        // And it is all still so the next day.
        await phone.leave()
        phone.pass(hours: 30)
        try await phone.end()
        await phone.open()
        if !(await phone.rest(within: 60)) { faults.append("the next day never comes to rest") }
        faults += whatTheReaderDid(facts, phone, world).filter { !faults.contains($0) }
            .map { "the next day: " + $0 }
        let read = facts.queue.prefix(6).map { Set($0.photographs) }
        let unread = phone.posts.contains { post in
            read.allSatisfy { $0.isDisjoint(with: post.orderedAssetIDs) }
        }
        // What they read last stands above the page the visit opens on.
        let here = phone.posts.firstIndex { $0.id == phone.page } ?? 0
        if unread, let first = phone.posts.dropFirst(here).prefix(5).firstIndex(where: {
            read.contains(Set($0.orderedAssetIDs))
        }) {
            faults.append("the next day: a post that was read is the \(first - here + 1). of the visit")
        }
        told = "epoch \(facts.epoch), \(facts.queue.count) posts became \(after.count),"
            + " \(phone.model.lovedPosts.count) loved, \(phone.model.hiddenItems.count) hidden,"
            + " \(again) looked at again, open after \(opened) ms"
        try await phone.end()
        try? FileManager.default.removeItem(at: phone.folder)
        return faults
    }

    // MARK: What cannot be made again

    private func whatTheReaderDid(
        _ facts: Facts, _ phone: PretendPhone, _ world: DiceWorld
    ) -> [String] {
        var faults: [String] = []
        let model = phone.model
        let loved = model.lovedPosts.map { Set($0.orderedAssetIDs) }
        for (number, post) in facts.loved.enumerated() where !loved.contains(Set(post)) {
            faults.append("heart \(number + 1) is lost or lost photographs")
        }
        if loved.count > facts.loved.count { faults.append("there is a heart nobody gave") }

        let never = Set(facts.never.joined()).union(facts.neverWithoutAPost ?? [])
        for post in model.posts {
            let photographs = Set(post.orderedAssetIDs)
            if !photographs.isDisjoint(with: never) {
                faults.append("photographs that are never to be shown are shown")
            }
            if facts.hidden.contains(where: { photographs.isSubset(of: $0) }) {
                faults.append("a hidden post is shown again")
            }
        }

        let items = model.hiddenItems
        for (name, groups) in [
            ("post", facts.hidden), ("photographs", facts.never),
            ("photographs of long ago", [facts.neverWithoutAPost ?? []]),
        ] {
            for (number, group) in groups.enumerated() where !group.isEmpty {
                let what = "hidden \(name) \(number + 1)"
                guard let item = items.first(where: { Set($0.assetIDs).isSuperset(of: group) })
                else {
                    faults.append("\(what) cannot be found in the list")
                    continue
                }
                if let wrong = Self.wrongDate(of: item, world) { faults.append("\(what) \(wrong)") }
            }
        }
        return faults
    }

    /// The list says when something was. That has to be when its photographs were taken.
    private static func wrongDate(of item: HiddenItem, _ world: DiceWorld) -> String? {
        let dates = item.assetIDs.compactMap { world.byID[$0]?.creationDate }
        guard let first = dates.min(), let last = dates.max() else { return "is empty" }
        let day = 86_400.0
        if item.date < first.addingTimeInterval(-day) || item.date > last.addingTimeInterval(day) {
            return "is listed under a day that is not its own"
        }
        let calendar = Calendar.current
        let words = item.dateText
        let own = calendar.component(.year, from: first)...calendar.component(.year, from: last)
        guard words.contains("\(own.upperBound)") else { return "is listed without a proper date" }
        // Every year in it is one of its own, and it does not name one day for years.
        let said = words.split { !$0.isNumber }.filter { $0.count == 4 }.map(String.init)
        if said.contains(where: { Int($0).map(own.contains) != true }) {
            return "is listed under a year that is not its own"
        }
        return own.count > 1 && !words.contains("\(own.lowerBound)")
            ? "is of several years and listed under one" : nil
    }

    // MARK: What has to stay as it was

    private func theFeed(_ facts: Facts, _ after: [PostSpec]) -> [String] {
        var faults: [String] = []
        let condemned = Set(facts.condemned), loved = facts.loved.map(Set.init)
        let now = Dictionary(after.map { ($0.id, $0.orderedAssetIDs) }) { first, _ in first }
        for (number, post) in facts.queue.enumerated() {
            let isLoved = loved.contains(Set(post.photographs))
            let mayLeave = isLoved ? [] : condemned.intersection(post.photographs)
            guard let photographs = now[post.id] else {
                if mayLeave.isEmpty { faults.append("post \(number + 1) has left") }
                continue
            }
            let left = Set(post.photographs).subtracting(photographs)
            if !left.isSubset(of: mayLeave) {
                faults.append("post \(number + 1) lost \(left.subtracting(mayLeave).count) photographs")
            }
            if !mayLeave.isDisjoint(with: photographs) {
                faults.append("post \(number + 1) keeps what may not stay")
            }
        }
        let before = facts.queue.map(\.id).filter { now[$0] != nil }
        let kept = Set(before)
        if after.map(\.id).filter(kept.contains) != before { faults.append("another order") }
        return faults
    }

    private static func linesOfTheTrace() -> [[String: Any]] {
        let file = URL.applicationSupportDirectory.appending(path: "Replay/first-open-v1.ndjson")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }
}
#endif
