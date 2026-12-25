import SwiftUI
import MetalKit

// =====================================================================
// The globe's stage: the Metal view that draws the earth, under SwiftUI
// company — the halo behind it is a static radial gradient (compositor
// work, the Constellation's own trick), and everything above it (type,
// counters, the showcase photograph, the horizon) stays the loading
// screen's existing SwiftUI machinery.
// =====================================================================

struct GlobeStage: View {
    let model: GlobeModel
    /// The loading screen's cold-open switch; the globe fades up with it.
    let shown: Bool
    /// While a photograph has the stage the globe stops spending frames.
    let resting: Bool
    let still: Bool

    var body: some View {
        ZStack {
            // The atmosphere. Behind the sphere, never a blur pass — the
            // gradient IS the glow. It thins while a flight is close so
            // the surface reads instead.
            RadialGradient(
                colors: [
                    Color(red: 0.16, green: 0.19, blue: 0.30).opacity(0.55),
                    Color(red: 0.10, green: 0.12, blue: 0.20).opacity(0.20),
                    .clear,
                ],
                center: .center,
                startRadius: 0,
                endRadius: 410
            )
            .scaleEffect(1.12)
            .opacity(shown ? 1 : 0)

            GlobeMetalView(model: model, resting: resting, still: still)
                .opacity(shown ? 1 : 0)
        }
        .animation(.easeOut(duration: 1.4), value: shown)
        // Seen from close by, the ground runs past the edges of the stage and
        // has to go out into the dark instead of ending in a line.
        .overlay {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .clear, location: 0.12),
                    .init(color: .clear, location: 0.8),
                    .init(color: .black, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
    }
}

struct GlobeMetalView: UIViewRepresentable {
    let model: GlobeModel
    let resting: Bool
    let still: Bool

    func makeCoordinator() -> GlobeRenderer? {
        GlobeRenderer(model: model)
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: GlobeRenderer?) {
        uiView.isPaused = true
        uiView.delegate = nil
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        context.coordinator?.attach(to: view)
        apply(to: view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: MTKView) {
        model.still = still
        if still {
            // Reduce Motion: no continuous clock at all. The globe redraws
            // only when told (flights become cuts).
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            view.setNeedsDisplay()
        } else {
            view.enableSetNeedsDisplay = false
            view.isPaused = resting
        }
    }
}
