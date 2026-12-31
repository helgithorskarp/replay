import MetalKit
import SwiftUI

/// The earth on its stage. The Metal view draws all of it, the light around
/// the earth included, and goes out into black before its own edges, so it can
/// stand anywhere on black without showing where it ends.
struct GlobeStage: View {
    /// Where the globe stands on a whole screen, in shares of its height: how much
    /// the stage takes, and how far below the stage's middle the earth sits. Every
    /// screen with an earth shares them, so the one goes on where the other stopped.
    nonisolated static let band: CGFloat = 0.72
    nonisolated static let drop: CGFloat = 0.06
    /// The middle of the earth, where every light that is flown to ends up.
    nonisolated static let centre = UnitPoint(x: 0.5, y: drop + band / 2)

    let model: GlobeModel
    /// The earth fades up with it.
    let shown: Bool
    /// While something covers the globe, or nobody is on its page, it spends
    /// nothing at all.
    let resting: Bool
    /// Reduce Motion: it moves only when it is told to.
    let still: Bool
    @State private var savesPower = Self.phoneSparesItself
    /// It saves power, or is hot and has to get rid of the heat.
    private static var phoneSparesItself: Bool { PhoneState.isSavingPower || PhoneState.isHot }
    /// How long the drawn halves take to cover the plain ones.
    static let takingOver = 0.2

    var body: some View {
        GlobeMetalView(model: model, resting: resting, still: still || savesPower)
            .opacity(shown ? 1 : 0)
            .animation(
                .easeOut(duration: model.halves == 1 ? Self.takingOver : 0.6), value: shown
            )
            .background { if model.halves == 1 { EarthAsTheIcon() } }
            .allowsHitTesting(false)
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .NSProcessInfoPowerStateDidChange)
                    .merge(with: NotificationCenter.default
                        .publisher(for: ProcessInfo.thermalStateDidChangeNotification))
                    .receive(on: RunLoop.main)
            ) { _ in
                savesPower = Self.phoneSparesItself
            }
    }
}

/// The two halves before anything can be drawn: the first time of all the phone has
/// to compile the shaders first, and until then there would only be black. They
/// stand exactly where the shaders draw them, so nobody sees the one take over
/// from the other.
struct EarthAsTheIcon: View {
    var body: some View {
        RoomReader { stage in
            IconHalves(width: 2 * GlobeModel.radius(onStage: stage.size.height))
                .frame(width: stage.size.width, height: stage.size.height)
        }
    }
}

extension View {
    /// Puts a stage where the earth stands on a screen of this size.
    func standsAsTheEarth(on screen: CGSize) -> some View {
        frame(width: screen.width, height: screen.height * GlobeStage.band)
            .frame(maxHeight: .infinity, alignment: .top)
            .offset(y: screen.height * GlobeStage.drop)
            .accessibilityHidden(true)
    }
}

private struct GlobeMetalView: UIViewRepresentable {
    let model: GlobeModel
    let resting: Bool
    let still: Bool

    func makeCoordinator() -> GlobeRenderer { GlobeRenderer(model: model) }

    static func dismantleUIView(_ view: GlobeSurface, coordinator: GlobeRenderer) {
        view.isPaused = true
        view.delegate = nil
    }

    func makeUIView(context: Context) -> GlobeSurface {
        let view = GlobeSurface()
        context.coordinator.attach(to: view)
        view.renderer = context.coordinator
        return view
    }

    func updateUIView(_ view: GlobeSurface, context: Context) {
        model.still = still
        view.isResting = resting
    }
}

/// Draws only while it is in a window and nothing lies over it: a page made ahead of
/// the reader costs nothing until it comes into sight, nor does the one under Settings.
private final class GlobeSurface: MTKView {
    weak var renderer: GlobeRenderer?
    var isResting = false { didSet { pauseIfUnseen() } }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        renderer?.drawAgain()
        pauseIfUnseen()
    }

    /// What lies under a sheet or a question is dimmed, and that is all it is told.
    override func tintColorDidChange() {
        super.tintColorDidChange()
        pauseIfUnseen()
    }

    private func pauseIfUnseen() {
        isPaused = isResting || window == nil || tintAdjustmentMode == .dimmed
    }
}
