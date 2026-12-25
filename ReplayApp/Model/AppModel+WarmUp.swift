import Foundation

/// What can be made ready before there is a photograph to look at.
extension AppModel {
    /// Loads what the first photograph and the first arrangement would otherwise
    /// wait for: Vision's models, which take seconds the first time a phone uses
    /// them, the place names and the two small heads.
    ///
    /// Asked for while the welcome is on screen. It looks at one blank picture and
    /// ends, so somebody who never goes on has spent a few seconds of one core.
    ///
    /// - Parameter delay: leaves a screen that is just arriving its first frames.
    func makeReady(after delay: Duration = .zero) {
        guard isMakingFirstChapter else { return }
        if let readying {
            // They went on before it was done. Being waited for makes it hurry.
            if delay == .zero {
                Task.detached(priority: .userInitiated) { await readying.value }
            }
            return
        }
        let vision = vision
        readying = Task.detached(priority: delay == .zero ? .userInitiated : .utility) {
            try? await Task.sleep(for: delay)
            let start = ContinuousClock.now
            await vision.loadModels()
            let models = start.duration(to: .now)
            _ = Self.placeNames
            _ = Self.pipelineConfiguration
            await FirstOpenTrace.shared.mark("models.ready", [
                "modelsMs": Double(models.components.seconds) * 1_000
                    + Double(models.components.attoseconds) / 1e15,
            ])
        }
    }
}
