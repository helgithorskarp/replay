import MetalKit
import simd

/// Draws one `GlobeModel` into the view on the stage.
///
/// It asks the model for every frame and only spends one when there is
/// something new to see: sixty a second while the camera flies, a finger turns
/// the earth or lights come on, thirty while it turns by itself, none while it
/// stands still.
@MainActor
final class GlobeRenderer: NSObject, MTKViewDelegate {
    let model: GlobeModel

    private var painter: GlobePainter?
    private var lights = GlobeLights()
    private var builtGeneration = 0
    private var lastDraw: TimeInterval = 0
    private var lastLook: Look?
    /// How many frames have been drawn, for tests.
    private(set) var framesDrawn = 0

    /// Whatever a frame can differ in, apart from the lights.
    private struct Look: Equatable {
        var modelView: simd_float4x4
        var projection: simd_float4x4
        var distance: Double
        var alpha: Double
        var halves: Double
        var flare: Double
        var size: CGSize
    }

    init(model: GlobeModel) {
        self.model = model
    }

    func attach(to view: MTKView) {
        view.delegate = self
        view.colorPixelFormat = GlobePainter.pixelFormat
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.isOpaque = true
        view.backgroundColor = .black
        view.preferredFramesPerSecond = 30
        // Otherwise the lights are a different orange from everything SwiftUI
        // draws beside them.
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        Task { [weak self, weak view] in
            let painter = await Task.detached(priority: .userInitiated) {
                GlobePainter.shared
            }.value
            self?.painter = painter
            view?.device = painter?.device
        }
    }

    /// Beside the frames: a large library has thousands of photographs.
    private func sortLights() {
        let generation = model.generation
        builtGeneration = generation
        if let sorted = model.sorted { return lights = sorted }
        Task { [photographs = model.starPositions, before = lights] in
            let sorted = await Task.detached(priority: .userInitiated) {
                GlobeLights(photographs, after: before)
            }.value
            guard generation == builtGeneration else { return }
            lights = sorted
            drawAgain()
        }
    }

    /// The next frame is drawn whether or not anything changed: the view is
    /// new, has a new size or comes back on the screen.
    func drawAgain() { lastLook = nil }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { drawAgain() }

    func draw(in view: MTKView) {
        guard let painter else { return }
        // A page made ahead has its first picture ready, and no more than that. The
        // earth behind a photograph has one when its lights are known.
        let isLitNext = model.sorted != nil && !model.isLit
        guard framesDrawn == 0 || isLitNext || view.isInSight else {
            lastDraw = 0
            return
        }
        let now = CACurrentMediaTime()
        let dt = lastDraw == 0 ? 1.0 / 30 : min(now - lastDraw, 0.25)
        lastDraw = now
        model.advance(to: now, dt: dt)

        if model.generation != builtGeneration { sortLights() }
        let isLighting = lights.show(model.starsShown, dt: Float(dt))

        let size = view.drawableSize
        let look = Look(
            modelView: model.modelView,
            projection: model.projectionMatrix(
                aspect: Float(size.width / max(size.height, 1))
            ),
            distance: model.distance, alpha: model.globeAlpha,
            halves: model.halves, flare: model.flareAmount, size: size
        )
        let isNew = look != lastLook
        let isQuick = isLighting || model.flying || model.halves != lastLook?.halves
            || model.flareAmount != lastLook?.flare
        let rate = isQuick ? 60 : isNew ? 30 : 15
        if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }
        guard isNew || isLighting else { return }

        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let buffer = painter.queue.makeCommandBuffer()
        else { return }
        lastLook = look
        framesDrawn += 1

        var shown = lights.drawn
        if model.clusters.indices.contains(model.flareIndex) {
            let place = model.clusters[model.flareIndex]
            GlobeLights.swell(
                &shown, by: Float(model.flareAmount),
                at: GlobePainter.place(
                    latitude: place.latitude, longitude: place.longitude
                ),
                others: model.stays ? 0.5 : 1
            )
        }
        painter.draw(
            GlobeMoment(
                modelView: look.modelView, projection: look.projection,
                distance: Float(look.distance), alpha: Float(look.alpha),
                halves: Float(look.halves), lights: shown
            ),
            into: buffer, pass: pass, size: size, scale: view.contentScaleFactor
        )
        buffer.present(drawable)
        buffer.commit()
        if !shown.isEmpty { model.isLit = true }
    }
}

private extension UIView {
    /// The feed keeps a page it has left, hidden, in the same window.
    var isInSight: Bool {
        guard let window, convert(bounds, to: window).intersects(window.bounds) else {
            return false
        }
        return sequence(first: self as UIView, next: \.superview).allSatisfy { !$0.isHidden }
    }
}
