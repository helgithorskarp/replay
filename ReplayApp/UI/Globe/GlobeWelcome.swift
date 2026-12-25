import SwiftUI

/// The first screen of a build without the sample posts: the earth that the
/// wait screen goes on with. It is dark, because no photograph has been looked
/// at yet, and the lights come on after the button.
struct GlobeWelcome: View {
    /// The whole screen.
    let size: CGSize
    @State private var globe = GlobeModel()
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlobeStage(model: globe, shown: shown, resting: false, still: reduceMotion)
            .frame(width: size.width, height: size.height * GlobeStage.band)
            .frame(maxHeight: .infinity, alignment: .top)
            .offset(y: size.height * GlobeStage.drop)
            .accessibilityHidden(true)
            .onAppear {
                globe.loadLandDots()
                globe.globeAlpha = 1
                shown = true
            }
    }
}
