import Foundation
import Testing

@testable import ReplayCore

/// The overnight pass, on the phone that needs it: a scan somebody walked away
/// from has to be let in, or a big roll that cannot finish in one sitting never
/// finishes at all.
@Suite("Background window admission")
struct BackgroundWindowAdmissionTests {

    private func admits(
        complete: Bool = false, open: Bool = false, scored: Int = 0
    ) -> Bool {
        BackgroundPassPolicy.admitsWindow(
            firstPassComplete: complete, revealIsOpen: open, scoredAssetCount: scored
        )
    }

    @Test("a finished library is admitted")
    func completedIsAdmitted() { #expect(admits(complete: true)) }

    @Test("a feed that opened on its first chapter is admitted")
    func openRevealIsAdmitted() { #expect(admits(open: true, scored: 10)) }

    @Test("a wait somebody walked away from gets its window")
    func interruptedFirstPassIsAdmitted() { #expect(admits(scored: 300)) }

    @Test("a cold start still belongs in front of the user")
    func coldStartIsRefused() { #expect(!admits()) }
}
