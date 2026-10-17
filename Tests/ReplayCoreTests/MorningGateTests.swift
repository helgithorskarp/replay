import Foundation
import Testing

@testable import ReplayCore

/// THE MORNING TEST — the wall-clock half of the first-open law.
///
/// `DescribeQueueTests`' first-open sim counts LOOKS. The failure it answers
/// was a WALL-CLOCK
/// story: his 0819 trace ran thermal 0 at t=0, 1 at t=92.4 s, 2 at t=856.3 s,
/// and stayed serious for the whole 6,894 s tail. So this sim runs the same
/// engine against his ACTUAL seconds, with his ACTUAL describe latencies
/// (6,020 ms and 3,674 ms — the only two successful describes in 4,656 trace
/// lines), and asks the only question he will ask in the morning: has
/// anything actually LOOKED at the opening posts.
///
/// It asked about model WORDS until 0821. The words retired that night — a
/// caption is a place and a date, decided at the mint — so the question moved
/// to the artefact that is still bought with heat: the banked sentence the
/// editor's arms, the junk walls and the assembly stand on. The thermal
/// profile below, the measured look latencies and every wall-clock assertion
/// are his trace and are untouched.
@Suite("Morning gate")
struct MorningGateTests {

    /// His trace, as a function: seconds since scan start -> thermal.
    static func thermal(at seconds: Double) -> ThermalLevel {
        if seconds < 92.4 { return .nominal }
        if seconds < 856.3 { return .fair }
        return .serious
    }

    /// The two describes his phone actually completed, alternating.
    static let lookSeconds: [Double] = [6.020, 3.674]

    @MainActor
    final class Phone {
        var wall: Double = 0
        var bank: [String: Int] = [:]      // assetID -> wall second banked
        var resident = false
        var loads = 0
        var releases = 0
        var looks = 0
        var looksWhileSerious = 0
        var trace: [String] = []
        func emit(_ event: String, _ fields: [String: Any] = [:]) {
            var row: [String: Any] = [
                "e": event,
                "t": (wall * 10).rounded() / 10,
                "therm": MorningGateTests.thermal(at: wall).rawValue,
            ]
            for (k, v) in fields { row[k] = v }
            let data = try! JSONSerialization.data(
                withJSONObject: row, options: [.sortedKeys]
            )
            trace.append(String(decoding: data, as: UTF8.self))
        }
    }

    @MainActor
    @Test("his exact thermal story: the opening carries model words in the morning")
    func hisFailureProfileNowBanksTheOpening() async {
        let configuration = TuningConfiguration()
        let phone = Phone()

        // His feed: 107 posts, hero plus two members (the 0819 pass shipped
        // 107). The opening reach is the app's own formula.
        let openingReach = max(
            configuration.revealFinishingDepthPosts,
            2 * configuration.streamingRevealMinimumPosts
        )
        let posts: [DescribeScheduler.Post] = (0..<107).map { index in
            DescribeScheduler.Post(
                id: "post-\(index)",
                assetIDs: [
                    "hero-\(index)", "m-\(index)-0", "m-\(index)-1",
                ]
            )
        }
        // His scan: 15,451 assets, 6,894 s. 64-asset commit windows -> 241
        // windows, ~28.6 s of scoring apiece; the describe bite rides on top.
        let windows = 241
        let scoringSecondsPerWindow = 6893.8 / Double(windows)

        func plan(_ limit: Int) -> [DescribeTarget] {
            DescribeScheduler.plan(
                posts: posts,
                needsSentence: { phone.bank[$0] == nil },
                openingReach: openingReach,
                limit: limit
            )
        }

        func drain(
            lookBudget: Int, keepResident: Bool, ceiling: Double?
        ) async -> DescribeDrainOutcome {
            var scan = configuration
            if let ceiling { scan.finishingCoolCeilingSeconds = ceiling }
            let outcome = await DescribeQueueEngine.drain(
                lookBudget: lookBudget,
                configuration: scan,
                keepResidentOnBudgetSpent: keepResident,
                weightsAlreadyResident: phone.resident,
                admits: {
                    DescribeAdmission.admitsEvaluation(
                        thermal: MorningGateTests.thermal(at: phone.wall),
                        availableMemoryBytes: nil
                    )
                },
                describerOnFloor: { false },
                nextTargets: { limit in plan(limit) },
                execute: { target in
                    // The look costs his measured seconds, and the clock is
                    // what makes the thermal script bite.
                    let cost = MorningGateTests.lookSeconds[
                        phone.looks % MorningGateTests.lookSeconds.count
                    ]
                    if MorningGateTests.thermal(at: phone.wall) >= .serious {
                        phone.looksWhileSerious += 1
                        phone.emit("VIOLATION.inference.at.serious", [
                            "asset": target.assetID,
                        ])
                    }
                    phone.looks += 1
                    phone.wall += cost
                    switch target.kind {
                    case .sentence:
                        phone.bank[target.assetID] = Int(phone.wall)
                    }
                    return .banked
                },
                // Post-scan cooling is real wall time; mid-scan the ceiling is
                // 0 so the refusal yields back to scoring.
                cool: { _ in
                    phone.wall += configuration.finishingCoolRearmSeconds
                },
                releaseWeights: { phone.releases += 1 }
            )
            phone.loads += outcome.weightLoads
            phone.resident = outcome.weightsLeftResident
            return outcome
        }

        phone.emit("launch")
        var openingBankedAtHot = -1
        var hotAnnounced = false
        for _ in 0..<windows {
            _ = await drain(lookBudget: 2, keepResident: true, ceiling: 0)
            phone.wall += scoringSecondsPerWindow
            if !hotAnnounced,
               MorningGateTests.thermal(at: phone.wall) >= .serious {
                hotAnnounced = true
                openingBankedAtHot = (0..<openingReach).filter {
                    phone.bank["hero-\($0)"] != nil
                }.count
                phone.emit("thermal.serious", [
                    "openingHeroesBanked": openingBankedAtHot,
                    "looks": phone.looks,
                ])
            }
        }
        phone.emit("pass.complete", [
            "assets": 15451,
            "looks": phone.looks,
            "banked": phone.bank.count,
            "loads": phone.loads,
        ])

        // THE LAW: the opening was bought in the cool minutes.
        #expect(
            openingBankedAtHot >= 12,
            "only \(openingBankedAtHot) opening heroes banked before serious"
        )
        #expect(openingBankedAtHot == openingReach)
        #expect(!phone.resident, "a hot phone must not hold the weights")

        // THE FINISHING STAGE, still serious to the end of the trace. One
        // drain, not two: the words phase that used to follow this one is
        // gone with the words.
        let evidence = await drain(
            lookBudget: FinishingCoolPolicy.evidenceLookBudget(
                configuration: configuration
            ),
            keepResident: true,
            ceiling: nil
        )
        phone.emit("finishing.done", [
            "stop": String(describing: evidence.stop),
            "looks": evidence.looks,
            "rearms": evidence.rearms,
            "banked": evidence.banked,
        ])

        // THE MORNING QUESTION. The finishing drain is refused — his phone
        // never cooled — so the opening stands on the sentences the scan's
        // cool minutes banked, and the captions themselves cost nothing at
        // all. Count what the reader meets.
        let openingWithModelSentences = (0..<12).filter {
            phone.bank["hero-\($0)"] != nil
        }.count
        phone.emit("opening.sentences", [
            "posts": 12,
            "modelSentences": openingWithModelSentences,
            "inferenceWhileSerious": phone.looksWhileSerious,
        ])
        #expect(openingWithModelSentences == 12)

        // ZERO INFERENCE AT SERIOUS — the whole session, scan and finishing.
        #expect(
            phone.looksWhileSerious == 0,
            "\(phone.looksWhileSerious) looks ran at thermal serious"
        )
        // HONEST ENDINGS.
        #expect(evidence.stop == .cooledOut)
        #expect(evidence.looks == 0)
        // THE RESIDENCY LAW across the whole session.
        #expect(phone.loads <= 2, "weights loaded \(phone.loads) times")
        #expect(!phone.resident)

        // The trace is the report: an agent gating this in the morning reads
        // these six lines and needs nothing else.
        for line in phone.trace { print("morning: " + line) }
    }
}
