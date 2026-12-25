import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// A photograph of the library while the reader waits. Nobody has measured yet
/// what a crop of it would lose, so it stands whole on its own ground.
struct ShowcaseImage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let assetID: String
    /// How far above a post's caption the words over it reach.
    let captionLift: CGFloat
    @State private var image: UIImage?
    /// Which photograph the displayed layers belong to. The view persists across
    /// asset changes, and the old photograph stays until the next one has arrived,
    /// so the two cross-dissolve without passing through black.
    @State private var shownAssetID: String?
    @State private var token: UUID?
    @State private var generation = UUID()
    @State private var lastSize: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let image {
                    ZStack(alignment: .topLeading) {
                        PageGround(color: ground)
                        PlacedPicture(
                            place: PicturePlace(
                                whole: image.size, page: proxy.size, scale: displayScale
                            ),
                            page: proxy.size, captionLift: captionLift
                        ) {
                            Image(uiImage: image).resizable()
                        }
                    }
                    .id(shownAssetID)
                    .transition(.opacity)
                }
            }
            .onAppear {
                lastSize = proxy.size
                request(size: proxy.size)
            }
            .onChange(of: assetID) {
                request(size: lastSize == .zero ? proxy.size : lastSize)
            }
            .onDisappear {
                model.photoLibrary.cancelImageRequest(token)
                token = nil
                generation = UUID()
                image = nil
                shownAssetID = nil
            }
        }
        .accessibilityHidden(true)
    }

    private var ground: PlateColor {
        .derived(
            from: [shownAssetID.flatMap { model.visionSignals[$0]?.meanLinearRGB }]
                .compactMap { $0 }
        )
    }

    private func request(size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        let requestGeneration = UUID()
        let requestedID = assetID
        generation = requestGeneration
        model.photoLibrary.cancelImageRequest(token)
        token = model.photoLibrary.requestDisplayImage(
            assetID: requestedID,
            targetSize: CGSize(
                width: size.width * displayScale,
                height: size.height * displayScale
            ),
            contentMode: .aspectFit
        ) { delivery in
            guard generation == requestGeneration,
                  delivery.requestedAssetID == requestedID
            else { return }
            // The cross-dissolve starts here, when the pixels exist. A second delivery
            // for the same asset (degraded, then final) keeps its identity and sharpens in
            // place with no fade.
            withAnimation(.easeInOut(duration: 0.9)) {
                shownAssetID = requestedID
                image = delivery.image
            }
        } unavailable: {}
    }
}

// MARK: - Launch
