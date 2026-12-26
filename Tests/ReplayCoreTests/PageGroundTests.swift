import Foundation
import Testing
@testable import ReplayCore

/// The colour behind the pictures and the shades behind the words.
@Suite("Ground and shade")
struct PageGroundTests {
    private func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    @Test("the ground has the pictures' hue and none of their brightness")
    func theGroundTakesTheHue() {
        // A warm room.
        let mount = PlateColor.derived(from: [[0.20, 0.16, 0.12]])
        #expect(mount.red > mount.green && mount.green > mount.blue)
        // White words read on it without any shade.
        #expect(1.05 / (linear(mount.red) + 0.05) > 12)
    }

    @Test("no photograph gives a loud ground", arguments: [
        [0.3, 0.0, 0.0], [0.0, 0.0, 0.3], [0.2, 0.0, 0.3], [0.4, 0.15, 0.0],
        [0.0, 0.3, 0.0], [0.3, 0.3, 0.3],
    ])
    func theMountIsAlwaysDark(mean: [Double]) {
        let mount = PlateColor.derived(from: [mean])
        let light = [mount.red, mount.green, mount.blue].map(linear)
        #expect(light.max()! <= PageMetrics.plateLevel * PageMetrics.plateChannelCap + 1e-6)
        // Every ground is as dark as every other one.
        let luminance = 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2]
        #expect(abs(luminance - PageMetrics.plateLevel) < 1e-6)
        // And the strongest channel is still the photograph's own.
        #expect(light[mean.firstIndex(of: mean.max()!)!] == light.max()!)
    }

    private func shade(_ frames: TemplateFrame..., rects: [NormalizedRect] = [.full]) -> PageShade {
        PageShade.needed(
            by: PageComposition(name: "", rects: rects, crops: frames.map { _ in .full }),
            frames: frames, on: .reference
        )
    }

    @Test("the shade is as strong as the light under the words, and no more")
    func theShadeFollowsTheLight() {
        // None at all in the night, and where words stand on anything brighter
        // never less than a lamp smaller than what was measured asks for.
        for light: UInt8 in [0, 30] { #expect(shade(.made(0.46, light: light)) == .none) }
        for light: UInt8 in [31, 60, 102] {
            #expect(shade(.made(0.46, light: light)) == PageShade(top: 0, bottom: 0.55))
        }
        let white = shade(.made(0.46, light: 255))
        #expect(white.bottom > 0.95 && white.top > 0.95)
        var last = 0.0
        for light in UInt8.min...UInt8.max {
            let needed = shade(.made(0.46, light: light)).bottom
            #expect(needed >= last)
            last = needed
        }
        // Words on the bare ground need none.
        #expect(shade(.made(1.5, light: 255), rects: [box(0, 0.35, 1, 0.3)]) == .none)
        // One at the top alone leaves the caption's ground bare.
        let high = shade(.made(1.1, light: 255), rects: [box(0, 0, 1, 0.42)])
        #expect(high.top > 0.9 && high.bottom == 0)
    }

    @Test("what nobody looked at, and what moves, is taken for white")
    func theUnknownIsWhite() {
        let white = shade(.made(0.46, light: 255))
        #expect(shade(TemplateFrame(aspect: 0.46)) == white)
        let clip = shade(.made(0.46, light: 0, isVideo: true))
        #expect(clip.top == white.top && clip.bottom == white.bottom)
        // What moves shows a long rise as a veil.
        #expect(clip.reach == PageMetrics.nearReach && white.reach > PageMetrics.nearReach)
    }

    @Test("a light under the clock or the signs across from it asks for the shade too", arguments: phones)
    func theClockCounts(phone: PageSize) {
        for column in [0, PhotoFraming.lightColumns - 1] {
            var frame = TemplateFrame.made(phone.aspect, light: 0)
            // Beside the wordmark and not under it.
            frame.framing?.light[column] = 255
            let shade = PageShade.needed(
                by: PageComposition(name: "", rects: [.full], crops: [.full]),
                frames: [frame], on: phone
            )
            #expect(shade.top > 0.9 && shade.bottom == 0)
        }
    }

    @Test("only the part of a picture that lies under the words counts")
    func theCropCounts() {
        // Dark on the left, where the words stand, and white on the right.
        var frame = TemplateFrame.made(1)
        frame.framing?.light = (0..<(PhotoFraming.lightColumns * PhotoFraming.lightRows)).map {
            $0 % PhotoFraming.lightColumns < PhotoFraming.lightColumns / 2 ? 0 : 255
        }
        func bottom(_ crop: NormalizedRect) -> Double {
            PageShade.needed(
                by: PageComposition(name: "", rects: [.full], crops: [crop]),
                frames: [frame], on: .reference
            ).bottom
        }
        #expect(bottom(box(0, 0, 0.46, 1)) == 0)
        #expect(bottom(box(0.54, 0, 0.46, 1)) > 0.95)
    }

    @Test("white words read on a picture of any light, on every phone", arguments: phones)
    func theWordsAlwaysRead(phone: PageSize) {
        for light in UInt8.min...UInt8.max {
            let frame = TemplateFrame.made(phone.aspect, light: light)
            let page = PageComposition(name: "", rects: [.full], crops: [.full])
            let shade = PageShade.needed(by: page, frames: [frame], on: phone)
            func contrast(at y: Double) -> Double {
                let clear = 1 - PageMetrics.scrimAlpha(at: y, on: phone, shade: shade)
                return 1.05 / (linear(Double(light) / 255 * clear) + 0.05)
            }
            // 4.5 to 1 for the caption, 3 to 1 for the wordmark, which is large.
            for y in stride(from: phone.captionTop, through: phone.captionFoot, by: 4) {
                #expect(contrast(at: y) >= 4.45, "\(light) at \(y)")
            }
            #expect(contrast(at: phone.wordmarkCentre) >= 2.95, "\(light)")
        }
    }

    @Test("the shade ends a little above the words, and further up on a white picture", arguments: phones)
    func theShadeStaysAtTheFoot(phone: PageSize) {
        func alpha(above: Double, _ strength: Double, reach: Double? = nil) -> Double {
            PageMetrics.scrimAlpha(
                at: phone.captionTop - above, on: phone,
                shade: PageShade(top: 0, bottom: strength, reach: reach)
            )
        }
        for (strength, reach) in [(0.55, 60.0), (0.7, 60), (0.85, 105), (1, 150)] {
            #expect(alpha(above: reach + 0.1, strength) < 1e-6, "\(strength)")
            #expect(alpha(above: reach - 10, strength) > 0, "\(strength)")
        }
        #expect(alpha(above: 60, 1, reach: PageMetrics.nearReach) < 1e-6)
        // On a white wall it rises so slowly that nobody sees where it begins.
        for above in 0..<150 {
            let step = alpha(above: Double(above), 1) - alpha(above: Double(above) + 1, 1)
            #expect(step >= 0 && step < 0.006, "\(above)")
        }
    }

    @Test("larger type keeps its shade", arguments: [0.0, 90.0])
    func theCaptionReadsWhenItGrows(captionGrowth: Double) {
        let page = PageSize.reference
        for y in stride(from: page.captionTop - captionGrowth, through: page.captionFoot, by: 1) {
            let grey = 1 - PageMetrics.scrimAlpha(at: y, on: page, captionGrowth: captionGrowth)
            #expect(1.05 / (linear(grey) + 0.05) >= 4.5, "\(y)")
        }
    }
}
