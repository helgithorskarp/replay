import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// The sky's one-time entrance, a soft wavefront from the oldest frame to the
/// newest. An offset mask animates reliably on the compositor, and it is removed
/// when the sweep is done, so no compositing pass remains.
struct SweepReveal: ViewModifier {
    let progress: CGFloat
    let finished: Bool

    func body(content: Content) -> some View {
        if finished {
            content
        } else {
            content.mask { SweepMask(progress: progress) }
        }
    }
}

struct SweepMask: View {
    let progress: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Color.clear
                HStack(spacing: 0) {
                    Rectangle().fill(.white).frame(width: width + 40)
                    LinearGradient(
                        colors: [.white, .white.opacity(0)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 140)
                }
                .frame(width: width + 180, alignment: .leading)
                .offset(x: (width + 180) * (progress - 1))
            }
        }
    }
}

// MARK: - Horizon rendering

struct HorizonLine: View, Equatable {
    let width: CGFloat
    let progress: Double?
    let drawn: Bool

    nonisolated static func == (lhs: HorizonLine, rhs: HorizonLine) -> Bool {
        lhs.width == rhs.width && lhs.progress == rhs.progress
            && lhs.drawn == rhs.drawn
    }

    var body: some View {
        ZStack {
            Horizon.path(width: width, baseline: Horizon.bandBaseline)
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(
                    .white.opacity(0.15),
                    style: StrokeStyle(lineWidth: 1, lineCap: .round)
                )

            if let progress, drawn {
                let filled = max(0.004, min(progress, 1))
                // The glow is a wider, dimmer stroke of the same path rather
                // than a shadow: a shadow is a blur pass, and this line
                // re-renders every time real progress moves.
                Horizon.path(width: width, baseline: Horizon.bandBaseline)
                    .trim(from: 0, to: filled)
                    .stroke(
                        .white.opacity(0.16),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round)
                    )
                Horizon.path(width: width, baseline: Horizon.bandBaseline)
                    .trim(from: 0, to: filled)
                    .stroke(
                        .white.opacity(0.9),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
                    )
            }
        }
        .animation(.easeInOut(duration: 2.0), value: drawn)
        .animation(.smooth(duration: 0.7), value: progress)
        .allowsHitTesting(false)
    }
}

/// The catalogue: one point of light per story found, standing at its date.
struct MarkerLayer: View, Equatable {
    let width: CGFloat
    let markers: [CGFloat]
    let generation: Int

    nonisolated static func == (lhs: MarkerLayer, rhs: MarkerLayer) -> Bool {
        lhs.generation == rhs.generation && lhs.width == rhs.width
    }

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            for marker in markers.suffix(140) {
                let point = Horizon.point(
                    marker,
                    width: size.width,
                    baseline: Horizon.bandBaseline
                )
                context.fill(
                    Path(CGRect(x: point.x - 0.5, y: point.y - 9, width: 1, height: 9)),
                    with: .linearGradient(
                        Gradient(colors: [.white.opacity(0), .white.opacity(0.42)]),
                        startPoint: CGPoint(x: point.x, y: point.y - 9),
                        endPoint: CGPoint(x: point.x, y: point.y)
                    )
                )
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: point.x - 5, y: point.y - 5, width: 10, height: 10
                        )
                    ),
                    with: .color(.white.opacity(0.13))
                )
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: point.x - 1.7, y: point.y - 1.7, width: 3.4, height: 3.4
                        )
                    ),
                    with: .color(.white.opacity(0.95))
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Failure
