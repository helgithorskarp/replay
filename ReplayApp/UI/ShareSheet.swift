import LinkPresentation
import UIKit

/// The system's own share sheet, put up by hand.
///
/// By hand because its files can only be removed once it is really gone, and
/// because it may only open when nothing else is in front of the feed.
@MainActor
enum ShareSheet {
    /// Room for the last receiver to finish copying after the sheet has closed.
    private static let handover = Duration.seconds(30)

    /// `title` is what the head of the sheet says instead of the name of a file.
    static func present(
        _ files: [URL], title: String? = nil,
        whenClosed: @escaping @MainActor () -> Void
    ) {
        guard let host = topController else { return whenClosed() }
        let items: [Any] = title.map { title in
            files.map { SharedFile($0, title: title) }
        } ?? files
        let sheet = UIActivityViewController(
            activityItems: items, applicationActivities: nil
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

    static func explain(
        _ error: ShareError, isOne: Bool, tryAgain: @escaping @MainActor () -> Void
    ) {
        let words = error.words(isOne: isOne)
        let alert = UIAlertController(
            title: words.title, message: words.message, preferredStyle: .alert
        )
        alert.overrideUserInterfaceStyle = .dark
        if error == .inCloud {
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            let again = UIAlertAction(title: "Try again", style: .default) { _ in tryAgain() }
            alert.addAction(again)
            alert.preferredAction = again
        } else {
            alert.addAction(UIAlertAction(title: "OK", style: .default))
        }
        topController?.present(alert, animated: true)
    }

    /// Returns once no page is moving and nothing covers the feed. The main run
    /// loop leaves its default mode for as long as a scroll view is tracking or
    /// settling. A menu or a question that is open keeps its place: a sheet over
    /// it would hide what the reader is in the middle of, and UIKit ignores one
    /// that arrives while the other is on its way in or out.
    static func untilTheFeedIsFree() async {
        repeat {
            await withCheckedContinuation { continuation in
                RunLoop.main.perform(inModes: [.default]) { continuation.resume() }
            }
            guard window?.rootViewController?.presentedViewController != nil
            else { return }
            try? await Task.sleep(for: .milliseconds(50))
        } while !Task.isCancelled
    }

    /// The full bleed the feed's pages are drawn in.
    static var pageSize: CGSize {
        window?.bounds.size ?? CGSize(width: 440, height: 956)
    }

    private static var window: UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    private static var topController: UIViewController? {
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

/// One file, with a picture and a date for the head of the sheet.
private final class SharedFile: NSObject, UIActivityItemSource {
    private let file: URL
    private let title: String

    init(_ file: URL, title: String) {
        self.file = file
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_: UIActivityViewController) -> Any { file }

    func activityViewController(
        _: UIActivityViewController, itemForActivityType _: UIActivity.ActivityType?
    ) -> Any? { file }

    func activityViewControllerLinkMetadata(
        _: UIActivityViewController
    ) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.imageProvider = NSItemProvider(contentsOf: file)
        return metadata
    }
}
