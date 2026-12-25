import AVFoundation
import Photos
import ReplayCore
import SwiftUI

struct PermissionDeniedView: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model

    /// `.restricted` is not `.denied`: Screen Time or a device-management profile
    /// bars photo access, and it cannot be granted from the app's page in Settings.
    /// Both statuses land on this screen, so each needs its own words.
    private var isRestricted: Bool { model.photoAuthorization == .restricted }

    var body: some View {
        GeometryReader { screen in
            MessageScreen(
                title: isRestricted
                    ? "Photo access is blocked on this iPhone."
                    : "Replay needs your photos.",
                detail: isRestricted
                    ? "To change it, open Settings, Screen Time, Content & Privacy Restrictions, then Photos."
                    : "In Settings, tap Photos, then Full Access. You can also pick only some photos.",
                action: isRestricted ? nil : .init("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                },
                safeAreaInsets: screen.safeAreaInsets
            )
            // In here: outside, the reader would be told there is no safe area,
            // and the button would stand lower than on the feed's own pages.
            .overlay(alignment: .topLeading) { Wordmark() }
            .ignoresSafeArea()
        }
    }
}

// MARK: - Indexing

// The wait screen: one point of light per photograph, on a sky of date against
// time of day, or on a globe when the roll has places. A point brightens once
// Vision has looked at it, and each post takes a turn and marks the horizon.
// The GPU and Neural Engine belong to the scoring pass, so it stays cheap:
// equatable `Canvas` layers, motion by transforms, opacity and masks, no blur
// filters, and at most one full-size photograph resident.

/// The same page as every other screen with something to say.
struct FailureView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        GeometryReader { screen in
            MessageScreen(
                title: "Replay couldn’t open your feed.",
                detail: "\(message) Your photos are not affected.",
                // Leaves this screen at once, so a second tap finds nothing.
                action: .init("Try again") {
                    Task { await model.retryAfterFailure() }
                },
                safeAreaInsets: screen.safeAreaInsets
            )
            .overlay(alignment: .topLeading) { Wordmark() }
            .ignoresSafeArea()
        }
    }
}
