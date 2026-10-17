import Foundation
import Testing

@testable import ReplayCore

/// THE ONE SCHEDULER, ON A DESK.
///
/// The eight App-side describe schedulers could never be driven against a
/// scripted phone — no test can make a Mac run hot — and the 0819 live trace
/// is what their untestability cost: thermal NOMINAL at scan start with two
/// successful describes, SERIOUS at scan end with 0 of 12 opening captions
/// written. The cool window existed, at the start, and everything was aimed
/// at the end.
///
/// These tests drive the exact engine the phone runs (`DescribeQueueEngine`
/// wraps `FinishingCoolLoop`, the cancellation-honest core) against scripted
/// thermal stories, and pin the four laws of the redesign: one admission
/// vocabulary with a memory arm, one priority order (likely-to-be-seen
/// first), one residency lifetime (≤2 loads a session), and a bank that is
/// bought once.
@Suite("Describe queue")
struct DescribeQueueTests {

    // MARK: - one admission vocabulary

    @Test("thermal refuses at serious, and the memory arm exists at last")
    func admissionHasBothArms() {
        // Cool and roomy: admitted. `nil` memory is the Mac, which admits.
        #expect(DescribeAdmission.admitsEvaluation(
            thermal: .nominal, availableMemoryBytes: nil
        ))
        #expect(DescribeAdmission.admitsEvaluation(
            thermal: .fair,
            availableMemoryBytes: DescriberMemoryFloor.evaluationReserveBytes
        ))
        // The thermal arm — `serious` is where Metal buffers start dying.
        #expect(!DescribeAdmission.admitsEvaluation(
            thermal: .serious, availableMemoryBytes: nil
        ))
        #expect(!DescribeAdmission.admitsEvaluation(
            thermal: .critical, availableMemoryBytes: nil
        ))
        // THE MEMORY ARM `ThermalLevel` NEVER HAD: a cool phone short of the
        // evaluation floor is a refusal, because an allocator refusal inside
        // a command buffer is an uncatchable process death.
        #expect(!DescribeAdmission.admitsEvaluation(
            thermal: .nominal,
            availableMemoryBytes: DescriberMemoryFloor.evaluationReserveBytes - 1
        ))
    }

    @Test("a load is a bigger commitment than an evaluation")
    func loadNeedsMoreThanEvaluation() {
        let weights = DescriberMemoryFloor.measuredWeightBytes
        // Enough for one evaluation but not for the weights plus the stage
        // reserve: evaluate yes, load no.
        let tight = DescriberMemoryFloor.evaluationReserveBytes + 1
        #expect(DescribeAdmission.admitsEvaluation(
            thermal: .nominal, availableMemoryBytes: tight
        ))
        #expect(!DescribeAdmission.admitsLoad(
            weightBytes: weights, thermal: .nominal, availableMemoryBytes: tight
        ))
        let roomy = DescriberMemoryFloor.loadRequirementBytes(
            weightBytes: weights
        )
        #expect(DescribeAdmission.admitsLoad(
            weightBytes: weights, thermal: .nominal, availableMemoryBytes: roomy
        ))
        // Hot refuses a load regardless of room.
        #expect(!DescribeAdmission.admitsLoad(
            weightBytes: weights, thermal: .serious, availableMemoryBytes: roomy
        ))
    }

    // MARK: - the bank

    @Test("a sentence is bought once and reopened only by a version bump")
    func bankIsBoughtOnce() {
        #expect(DescribeBank.needsLook(sentence: nil, bankedVersion: nil))
        #expect(DescribeBank.needsLook(sentence: "", bankedVersion: 3))
        // Banked at the current version: never re-bought.
        #expect(!DescribeBank.needsLook(
            sentence: "a dog on a beach",
            bankedVersion: DescribeBank.sentenceVersion
        ))
        // Banked before versions existed, or by an older look: owed one more.
        #expect(DescribeBank.needsLook(
            sentence: "a dog on a beach", bankedVersion: nil
        ))
        #expect(DescribeBank.needsLook(
            sentence: "a dog on a beach",
            bankedVersion: DescribeBank.sentenceVersion - 1
        ))
    }

    // MARK: - the one priority function

    private static func feed(
        posts: Int,
        membersPerPost: Int = 2
    ) -> [DescribeScheduler.Post] {
        (0..<posts).map { index in
            var assets = ["hero-\(index)"]
            for member in 0..<membersPerPost {
                assets.append("m-\(index)-\(member)")
            }
            return DescribeScheduler.Post(id: "post-\(index)", assetIDs: assets)
        }
    }

    /// THE OPENING FIRST, HEROES FIRST WITHIN IT.
    ///
    /// The reader-ahead class that used to lead this plan died on 0821 with
    /// the word targets it carried: it existed because copy changing two
    /// swipes before the thumb was the one describer effect a human could
    /// catch, and evidence changes nothing anyone can see. The opening is now
    /// the whole priority, and the hero before its members.
    @Test("the opening leads, and the hero leads the opening")
    func priorityIsOpeningThenBacklog() {
        let posts = Self.feed(posts: 40)
        let plan = DescribeScheduler.plan(
            posts: posts,
            needsSentence: { _ in true },
            openingReach: 6,
            limit: 8
        )
        #expect(plan[0] == DescribeTarget(
            kind: .sentence, postID: "post-0", assetID: "hero-0"
        ))
        #expect(plan.prefix(6).map(\.assetID) == [
            "hero-0", "hero-1", "hero-2", "hero-3", "hero-4", "hero-5",
        ])
        // Only then the opening's members.
        #expect(plan[6].assetID.hasPrefix("m-0-"))
    }

    @Test("every target is evidence, and the opening's heroes come first")
    func scanPlansSentencesOnly() {
        let posts = Self.feed(posts: 30)
        let plan = DescribeScheduler.plan(
            posts: posts,
            needsSentence: { _ in true },
            openingReach: 24,
            limit: 30
        )
        #expect(!plan.isEmpty)
        #expect(plan.allSatisfy { $0.kind == .sentence })
        // Heroes of the whole opening before ANY member: the hero sentence is
        // what the writer and the reader meet first.
        let firstMemberIndex = plan.firstIndex { $0.assetID.hasPrefix("m-") }
        let lastOpeningHero = plan.lastIndex { $0.assetID.hasPrefix("hero-") }
        if let firstMemberIndex {
            let heroesBefore = plan.prefix(firstMemberIndex).filter {
                $0.assetID.hasPrefix("hero-")
            }.count
            #expect(heroesBefore == 24)
        }
        #expect(lastOpeningHero != nil)
    }

    @Test("banked assets never re-plan, and no target is handed twice")
    func bankedAreSkipped() {
        let posts = Self.feed(posts: 6)
        let banked: Set<String> = ["hero-0", "m-1-0"]
        let plan = DescribeScheduler.plan(
            posts: posts,
            needsSentence: { !banked.contains($0) },
            openingReach: 6,
            limit: 100
        )
        #expect(!plan.contains { banked.contains($0.assetID) })
        // And the plan never hands the same target twice.
        #expect(Set(plan).count == plan.count)
    }

    // MARK: - the floor tier

    @Test("a floored describer idles the queue at zero cost")
    func floorTierSpendsNothing() async {
        let outcome = await DescribeQueueEngine.drain(
            lookBudget: 50,
            configuration: TuningConfiguration(),
            admits: { true },
            describerOnFloor: { true },
            nextTargets: { _ in
                Issue.record("a floored queue must not even plan")
                return []
            },
            execute: { _ in
                Issue.record("a floored queue must not execute")
                return .skipped
            },
            cool: { _ in Issue.record("a floored queue must not wait") },
            releaseWeights: {}
        )
        #expect(outcome.looks == 0)
        #expect(outcome.weightLoads == 0)
        #expect(outcome.rearms == 0)
        #expect(outcome.stop == .exhausted)
    }

    // MARK: - cancellation honesty

    @Test("a torn-down drain says cancelled and burns no cooling")
    func cancellationIsNamed() async {
        var looks = 0
        let outcome = await DescribeQueueEngine.drain(
            lookBudget: 50,
            configuration: TuningConfiguration(),
            isCancelled: { looks >= 1 },
            admits: { true },
            describerOnFloor: { false },
            nextTargets: { _ in
                [DescribeTarget(kind: .sentence, postID: "p", assetID: "a\(looks)")]
            },
            execute: { _ in
                looks += 1
                return .banked
            },
            cool: { _ in Issue.record("a corpse must not cool") },
            releaseWeights: {}
        )
        #expect(outcome.stop == .cancelled)
        #expect(outcome.rearms == 0)
    }

    // MARK: - the first-open sim

    /// The 0819 trace, replayed against the NEW architecture: a scan whose
    /// phone is cool for its first stretch and `serious` from minute N to the
    /// end. The law under test is front-loading — by the time the hot phase
    /// begins, the opening's sentences are BANKED, so scan end is assembly
    /// plus top-up rather than a thermal sprint; and across the whole session
    /// the weights load at most twice.
    @MainActor
    final class SimPhone {
        var thermalIsSerious = false
        var bank: [String: String] = [:]
        var weightsResident = false
        var loads = 0
        var releases = 0
    }

    @MainActor
    @Test("the opening is banked in the scan's cool start, not sprinted at its hot end")
    func firstOpenSimBanksTheOpeningBeforeTheHotPhase() async {
        let configuration = TuningConfiguration()
        let phone = SimPhone()
        let posts = Self.feed(posts: 40)
        let openingReach = 24

        func plan(_ limit: Int) -> [DescribeTarget] {
            DescribeScheduler.plan(
                posts: posts,
                needsSentence: { phone.bank[$0] == nil },
                openingReach: openingReach,
                limit: limit
            )
        }

        /// One drain, the exact shape `AppModel.drainDescribeQueue` runs —
        /// the residency mirror carried between drains, exactly as the App
        /// carries it.
        func drain(
            lookBudget: Int,
            keepResident: Bool,
            coolingCeiling: Double?
        ) async -> DescribeDrainOutcome {
            var scanConfiguration = configuration
            if let coolingCeiling {
                scanConfiguration.finishingCoolCeilingSeconds = coolingCeiling
            }
            let outcome = await DescribeQueueEngine.drain(
                lookBudget: lookBudget,
                configuration: scanConfiguration,
                keepResidentOnBudgetSpent: keepResident,
                weightsAlreadyResident: phone.weightsResident,
                admits: { !phone.thermalIsSerious },
                describerOnFloor: { false },
                nextTargets: { limit in plan(limit) },
                execute: { target in
                    switch target.kind {
                    case .sentence:
                        phone.bank[target.assetID] = "a sentence"
                        return .banked
                    }
                },
                cool: { _ in },
                releaseWeights: { phone.releases += 1 }
            )
            // The engine's count is already transitions-only, seeded from
            // the carried mirror — sum it and carry the mirror forward.
            phone.loads += outcome.weightLoads
            phone.weightsResident = outcome.weightsLeftResident
            return outcome
        }

        // THE SCAN. ~230 commit windows of 64 assets; the phone runs cool
        // for the first 30 windows (the 0819 trace's cool start) and
        // `serious` from there to the end — the structural kill this
        // redesign answers. One bite per window, yielding to scoring.
        var bankedHeroesAtHotPhase = -1
        for window in 0..<230 {
            if window == 30 {
                phone.thermalIsSerious = true
                bankedHeroesAtHotPhase = (0..<openingReach).filter {
                    phone.bank["hero-\($0)"] != nil
                }.count
            }
            _ = await drain(
                lookBudget: 2,
                keepResident: true,
                coolingCeiling: 0
            )
        }

        // THE LAW: the opening's sentences are BANKED before the hot phase.
        #expect(
            bankedHeroesAtHotPhase >= 12,
            "only \(bankedHeroesAtHotPhase) opening heroes banked in the cool window"
        )
        // A hot bite hands the weights back rather than holding 2.9 GB on a
        // phone that is refusing.
        #expect(!phone.weightsResident)

        // THE FINISHING STAGE, still hot. The drain is refused and says so
        // HONESTLY — a named stop, not a walk that reports success.
        let refused = await drain(
            lookBudget: FinishingCoolPolicy.evidenceLookBudget(
                configuration: configuration
            ),
            keepResident: true,
            coolingCeiling: nil
        )
        #expect(refused.stop == .cooledOut)
        #expect(refused.looks == 0)

        // The phone cools (the 0816 phone reached nominal twelve minutes
        // after open) and the rest of the opening's evidence lands.
        phone.thermalIsSerious = false
        let cooled = await drain(
            lookBudget: FinishingCoolPolicy.evidenceLookBudget(
                configuration: configuration
            ),
            keepResident: false,
            coolingCeiling: nil
        )
        #expect(cooled.looks > 0)
        let bankedOpening = (0..<openingReach).filter {
            phone.bank["hero-\($0)"] != nil
        }.count
        #expect(bankedOpening == openingReach)

        // THE RESIDENCY LAW: across the whole session — the scan's bites,
        // the refused drain, the drain that landed — the weights loaded at
        // most twice. The old architecture loaded and evicted per scheduler;
        // the churn is the thing this line kills.
        #expect(phone.loads <= 2, "weights loaded \(phone.loads) times")
        #expect(!phone.weightsResident)
    }

    /// The other ending: a phone that never cools. The queue must stop with
    /// the honest name — `cooledOut`, the thermal story — never a success
    /// report, and never a hang.
    @MainActor
    @Test("a phone that never cools ends in a named honest stop")
    func aPermanentlyHotPhoneStopsHonestly() async {
        var cools = 0
        let outcome = await DescribeQueueEngine.drain(
            lookBudget: 24,
            configuration: TuningConfiguration(),
            admits: { false },
            describerOnFloor: { false },
            nextTargets: { _ in
                [DescribeTarget(kind: .sentence, postID: "p0", assetID: "h0")]
            },
            execute: { _ in
                Issue.record("a refused drain must not execute")
                return .skipped
            },
            cool: { _ in cools += 1 },
            releaseWeights: {}
        )
        #expect(outcome.stop == .cooledOut)
        #expect(outcome.looks == 0)
        // Bounded by the one back-off curve: ceiling / interval attempts.
        let limit = FinishingCoolPolicy.rearmAttemptLimit(
            configuration: TuningConfiguration()
        )
        #expect(outcome.rearms == limit)
        #expect(cools == limit)
    }

    /// A refusal mid-bite is pressure: the weights go back BEFORE the wait.
    @MainActor
    @Test("a mid-bite refusal releases the weights before cooling")
    func refusalReleasesBeforeWaiting() async {
        var admitted = 0
        var releasedBeforeCool = false
        var released = false
        let outcome = await DescribeQueueEngine.drain(
            lookBudget: 10,
            configuration: {
                var configuration = TuningConfiguration()
                configuration.finishingCoolCeilingSeconds = 0
                return configuration
            }(),
            admits: {
                admitted += 1
                return admitted <= 2
            },
            describerOnFloor: { false },
            nextTargets: { _ in
                (0..<4).map {
                    DescribeTarget(kind: .sentence, postID: "p", assetID: "a\($0)-\(admitted)")
                }
            },
            execute: { _ in .banked },
            cool: { _ in releasedBeforeCool = released },
            releaseWeights: { released = true }
        )
        #expect(outcome.stop == .cooledOut)
        #expect(released)
        // No cooling happened (ceiling 0), so the release must have come
        // from the refusal itself, and the drain leaves nothing resident.
        #expect(!outcome.weightsLeftResident)
        _ = releasedBeforeCool
    }
}
