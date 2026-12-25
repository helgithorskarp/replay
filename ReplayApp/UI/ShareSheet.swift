import UIKit

/// The system's own share sheet, put up by hand.
///
/// By hand because it has to open over whichever feed asked, the main one or
/// one that is itself a cover, and because its files can only be removed once
/// it is really gone.
@MainActor
enum ShareSheet {
    /// Room for the last receiver to finish copying after the sheet has closed.
    private static let handover = Duration.seconds(30)

    static func present(_ files: [URL], whenClosed: @escaping @MainActor () -> Void) {
        guard let host = topController else { return whenClosed() }
        let sheet = UIActivityViewController(
            activityItems: files, applicationActivities: nil
        )
        sheet.completionWithItemsHandler = { [weak sheet] activity, completed, _, _ in
            Task { @MainActor in
                if activity != nil, !completed {
                    // Backing out of Messages returns to the sheet, which still
                    // needs its files for the next choice.
                    try? await Task.sleep(for: .seconds(1))
                    guard sheet?.presentingViewController == nil else { return }
                }
                if completed { try? await Task.sleep(for: handover) }
                whenClosed()
            }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        host.present(sheet, animated: true)
    }

    static func explain(_ error: ShareError) {
        let alert = switch error {
        case .inCloud:
            UIAlertController(
                title: "Some of this is still in iCloud.",
                message: "Connect to the internet and try again.",
                preferredStyle: .alert
            )
        case .failed:
            UIAlertController(
                title: "Couldn’t share this",
                message: "Try again in a moment.",
                preferredStyle: .alert
            )
        }
        alert.overrideUserInterfaceStyle = .dark
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        topController?.present(alert, animated: true)
    }

    /// Returns once no finger, no page and no menu is moving. The main run loop
    /// leaves its default mode for as long as a scroll view is tracking or
    /// settling, and UIKit ignores anything presented over a menu or a sheet
    /// that is on its way in or out.
    static func untilNothingMoves() async {
        repeat {
            await withCheckedContinuation { continuation in
                RunLoop.main.perform(inModes: [.default]) { continuation.resume() }
            }
            guard isChanging else { return }
            try? await Task.sleep(for: .milliseconds(50))
        } while !Task.isCancelled
    }

    private static var isChanging: Bool {
        var top = window?.rootViewController
        while let next = top?.presentedViewController {
            if next.isBeingPresented || next.isBeingDismissed { return true }
            top = next
        }
        return false
    }

    /// The full bleed the feed's pages are drawn in.
    static var pageSize: CGSize {
        window?.bounds.size ?? CGSize(width: 440, height: 956)
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    private static var topController: UIViewController? {
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
