import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// From the first frame after the icon to the last post, one screen.
///
/// The feed lies underneath. On top of it stands the opening with its one earth,
/// from the welcome to the landing, and on top of that the words that ask for
/// something. The mark at the top left is there from the first frame on.
struct ReplayRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    @State private var opening = Opening()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
                // The glass every page is planned for, known before there is a
                // feed. Read inside `ignoresSafeArea`: outside it this is the
                // screen without its status bar and home indicator.
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    guard size.width > 0, size.height > 0 else { return }
                    model.pageMeasured(size, pixels: displayScale)
                }
                .ignoresSafeArea()
            // The feed measures the safe area itself, so nothing around it may
            // take it away.
            screen
                .transition(.identity)
                .environment(\.standingEarth, standingEarth)
                // A finger that is quicker than the last of the opening is taken.
                .allowsHitTesting(!model.isArriving || opening.isLanded)
                .accessibilityHidden(model.isArriving)
            if isOpening {
                OpeningView(opening: opening)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            words
                .transition(.opacity)
            if isOpening || model.phase == .restoring || model.waitsForItsVisit {
                Color.clear
                    .overlay(alignment: .topLeading) { Wordmark() }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .animation(ReplayStyle.reducedMotion, value: page)
        .animation(ReplayStyle.reducedMotion, value: isOpening)
        .sensoryFeedback(.success, trigger: model.isArriving) { was, now in was && !now }
        // The earth opening is all that says it otherwise. VoiceOver says these
        // words and then goes to the new screen.
        .onChange(of: model.isArriving) { was, now in
            guard was, !now else { return }
            UIAccessibility.post(
                notification: .screenChanged, argument: "Your feed is ready."
            )
        }
        // Without a feed the words of the page that came instead say it.
        .onChange(of: model.phase) { was, now in
            switch now {
            case .failed: break
            // After the wait, or after the question for the photographs.
            case .emptyLibrary, .permissionDenied:
                guard was == .indexing || was == .needsPermission else { return }
            default: return
            }
            Listener.goTo(in: { Self.window }) {
                $0.accessibilityTraits.contains(.header) && $0.accessibilityLabel != Wordmark.name
            }
        }
        .preferredColorScheme(.dark)
        .keepsItsColours()
        #if DEBUG
        // Only the inspector's export fails out loud like this.
        .alert(
            "Manstu couldn’t finish that",
            isPresented: Binding(
                get: { model.presentedError != nil },
                set: { if !$0 { model.presentedError = nil } }
            ),
            actions: {
                Button("OK", role: .cancel) { model.presentedError = nil }
            },
            message: {
                Text(model.presentedError ?? "")
            }
        )
        #endif
    }

    static var window: UIWindow? {
        UIApplication.shared.connectedScenes.lazy
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    private var isOpening: Bool {
        switch model.phase {
        case .needsPermission, .permissionDenied, .indexing, .failed: true
        default: model.isArriving || opening.isLanding
        }
    }

    /// The page that says there is nothing to show goes on with the earth of the
    /// wait before it.
    private var standingEarth: GlobeModel? {
        model.phase == .emptyLibrary && opening.isEarthShown ? opening.globe : nil
    }

    /// What is said in front of the earth, if anything.
    private var page: Int {
        switch model.phase {
        case .needsPermission: 1
        case .permissionDenied: 2
        case .failed: 3
        default: 0
        }
    }

    @ViewBuilder
    private var screen: some View {
        if model.showsTheFeed { FeedView() }
    }

    @ViewBuilder
    private var words: some View {
        switch model.phase {
        case .needsPermission: WelcomeView(opening: opening)
        case .permissionDenied: PermissionDeniedView()
        case let .failed(message): FailureView(message: message)
        default: EmptyView()
        }
    }
}
