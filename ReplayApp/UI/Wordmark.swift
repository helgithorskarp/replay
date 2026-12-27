import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// The mark at the point and the size it has in the feed, so launch, the wait
/// and the first post are one screen on which only the picture changes.
struct Wordmark: View {
    /// What the app is called. The code and what it has stored on phones keep its
    /// first name, Replay.
    nonisolated static let name = "Manstu"

    var body: some View {
        Text(Self.name)
            .font(ReplayStyle.wordmark)
            .tracking(ReplayStyle.wordmarkTracking)
            .foregroundStyle(ReplayStyle.ink)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
            .accessibilityAddTraits(.isHeader)
            .frame(height: ReplayStyle.button)
            .padding(.leading, ReplayStyle.margin)
            .padding(.top, ReplayStyle.headerTop)
    }
}
