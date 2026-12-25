import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// The mark at the point and the size it has in the feed, so launch, the wait
/// and the first post are one screen on which only the picture changes.
struct Wordmark: View {
    var body: some View {
        Text("Replay")
            .font(ReplayStyle.wordmark)
            .tracking(ReplayStyle.wordmarkTracking)
            .foregroundStyle(ReplayStyle.ink)
            .shadow(color: .black.opacity(0.85), radius: 2)
            .shadow(color: .black.opacity(0.7), radius: 7, y: 2)
            .accessibilityAddTraits(.isHeader)
            .frame(height: ReplayStyle.button)
            .padding(.leading, ReplayStyle.margin)
            .padding(.top, ReplayStyle.headerTop)
    }
}
