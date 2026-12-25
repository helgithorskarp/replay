import AVFoundation
import Photos
import ReplayCore
import SwiftUI

struct ReplayRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            screen
                .allowsHitTesting(!model.isArriving)
                .accessibilityHidden(model.isArriving)
            // On top of the first post until its photographs are drawn, and
            // then it dissolves into them.
            if model.isWaiting {
                // Below and not over: the wait screen draws to its edges.
                VStack(spacing: 0) {
                    IndexingView()
                    StorageNotice()
                        .padding(.horizontal, ReplayStyle.margin)
                        // This screen does not scroll, and at the largest
                        // sizes the notice alone would fill a small one.
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                .background(.black)
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
                .zIndex(1)
            }
        }
        .animation(
            reduceMotion ? ReplayStyle.reducedMotion : ReplayStyle.arrival,
            value: model.isWaiting
        )
        .sensoryFeedback(.success, trigger: model.isArriving) { was, now in was && !now }
        // The globe dissolving is all that says it otherwise. VoiceOver says
        // these words and then goes to the new screen.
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

    private var screen: some View {
        Group {
            switch model.phase {
            case .restoring:
                LaunchPlaceholder()
            case .needsPermission:
                PhotoPermissionView()
            case .permissionDenied:
                PermissionDeniedView()
            case .indexing:
                Color.black.ignoresSafeArea()
            case .ready, .emptyLibrary:
                FeedView()
            case let .failed(message):
                FailureView(message: message)
            }
        }
    }
}

// MARK: - Shared

private struct LaunchPlaceholder: View {
    var body: some View {
        Wordmark()
            .frame(
                maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
            )
            .background(.black)
            .ignoresSafeArea()
    }
}

// MARK: - Intro sample posts
