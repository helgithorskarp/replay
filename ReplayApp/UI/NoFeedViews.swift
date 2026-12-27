import SwiftUI

/// Stands on the earth of the opening, like the question before it.
struct PermissionDeniedView: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model

    var body: some View {
        MessageScreen(words, earth: .standing)
            .ignoresSafeArea()
    }

    /// `.restricted` is not `.denied`: Screen Time or a device-management profile
    /// bars photo access, and it cannot be granted from the app's page in Settings.
    private var words: MessageScreen.Words {
        guard model.photoAuthorization != .restricted else {
            return .init(
                title: "Photo access is blocked on this iPhone",
                detail: "To change it, open Settings, Screen Time, Content & Privacy Restrictions, then Photos."
            )
        }
        // The button opens the app's own page in Settings, and on iOS 27 it may only
        // open Settings. The whole way there is right in both cases.
        return .init(
            title: "Manstu needs your photos",
            detail: "In Settings, open Apps, Manstu, Photos, then choose Full or Limited Access.\nEverything stays on this iPhone.",
            action: .init("Open Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(url)
            }
        )
    }
}

struct FailureView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        MessageScreen(
            title: "Manstu couldn’t open your feed",
            detail: "\(message) Your photos are not affected.",
            // Leaves this screen at once, so a second tap finds nothing.
            action: .init("Try again") { Task { await model.retryAfterFailure() } },
            earth: .standing
        )
        .ignoresSafeArea()
    }
}
