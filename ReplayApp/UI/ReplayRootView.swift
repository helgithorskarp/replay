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
    @State private var isEarthCovered = false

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
                OpeningView(opening: opening, isCovered: isEarthCovered)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            words
                .transition(.opacity)
            if isOpening || model.phase == .restoring {
                Color.clear
                    .overlay(alignment: .topLeading) { Wordmark() }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .animation(ReplayStyle.reducedMotion, value: model.phase == .needsPermission)
        .animation(ReplayStyle.reducedMotion, value: model.phase == .permissionDenied)
        .sensoryFeedback(.success, trigger: model.isArriving) { was, now in was && !now }
        // The earth opening is all that says it otherwise. VoiceOver says these
        // words and then goes to the new screen.
        .onChange(of: model.isArriving) { was, now in
            guard was, !now else { return }
            UIAccessibility.post(
                notification: .screenChanged, argument: "Your feed is ready."
            )
        }
        .preferredColorScheme(.dark)
        .keepsItsColours()
        #if DEBUG
        // Only the inspector's export fails out loud like this.
        .alert(
            "Replay couldn’t finish that",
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

    private var isOpening: Bool {
        switch model.phase {
        case .needsPermission, .permissionDenied, .indexing: true
        default: model.isArriving || opening.isLanding
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch model.phase {
        case .ready, .emptyLibrary: FeedView()
        case let .failed(message): FailureView(message: message)
        default: EmptyView()
        }
    }

    @ViewBuilder
    private var words: some View {
        switch model.phase {
        case .needsPermission: WelcomeView(opening: opening, isEarthCovered: $isEarthCovered)
        case .permissionDenied: PermissionDeniedView()
        default: EmptyView()
        }
    }
}
