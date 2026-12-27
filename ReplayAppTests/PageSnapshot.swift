#if DEBUG
import Photos
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// The pixels of one hosted view, read back in points.
struct PageSnapshot {
    /// Pixels per point: the edge of a photograph rarely lands on a whole point.
    static let scale: CGFloat = 3

    private let width: Int
    private let height: Int
    private let bytes: [UInt8]

    /// sRGB, 0...1, at a point of the page.
    func colour(x: CGFloat, y: CGFloat) -> (red: Double, green: Double, blue: Double) {
        pixel(Int(x * Self.scale), Int(y * Self.scale))
    }

    private func pixel(_ x: Int, _ y: Int) -> (red: Double, green: Double, blue: Double) {
        let index = (min(height - 1, max(0, y)) * width + min(width - 1, max(0, x))) * 4
        return (
            Double(bytes[index]) / 255, Double(bytes[index + 1]) / 255,
            Double(bytes[index + 2]) / 255
        )
    }

    /// The top and bottom edge of everything of one colour in one column of the
    /// page: the middle one, unless told otherwise. A shade over it makes it
    /// darker and no other colour.
    func rows(like colour: UIColor, atX x: CGFloat? = nil) -> ClosedRange<CGFloat>? {
        let column = x.map { Int($0 * Self.scale) } ?? width / 2
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        colour.getRed(&red, green: &green, blue: &blue, alpha: nil)
        let matching = (0..<height).filter { y in
            let found = pixel(column, y)
            let light = max(found.red, found.green, found.blue)
            return light > 0.3 && abs(found.red / light - red) < 0.12
                && abs(found.green / light - green) < 0.12
                && abs(found.blue / light - blue) < 0.12
        }
        guard let first = matching.first, let last = matching.last else { return nil }
        return CGFloat(first) / Self.scale...CGFloat(last + 1) / Self.scale
    }

    /// The top and bottom edge of everything light, anywhere across the page.
    func rows(brighterThan level: Double) -> ClosedRange<CGFloat>? {
        let matching = (0..<height).filter { y in
            (0..<width).contains { x in
                let found = pixel(x, y)
                return min(found.red, found.green, found.blue) > level
            }
        }
        guard let first = matching.first, let last = matching.last else { return nil }
        return CGFloat(first) / Self.scale...CGFloat(last + 1) / Self.scale
    }

    /// How much of the page is dark all the way across, from one row on.
    func room(from y: CGFloat, upward: Bool = false, darkerThan level: Double = 0.4) -> CGFloat {
        let step = upward ? -1 : 1
        let first = Int((y * Self.scale).rounded()) + (upward ? -1 : 0)
        var row = first
        while (0..<height).contains(row), !(0..<width).contains(where: { x in
            let found = pixel(x, row)
            return max(found.red, found.green, found.blue) > level
        }) { row += step }
        return CGFloat(abs(row - first)) / Self.scale
    }

    @MainActor
    static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// Hosts the view full screen, waits until `ready`, and reads it. A page
    /// that never gets ready is returned as it stands, so that the assertion
    /// that follows says what is wrong with it.
    ///
    /// `wholeScreen: false` leaves the safe areas to the view, as the app does.
    @MainActor
    static func of(
        _ view: some View, size: CGSize, wholeScreen: Bool = true,
        until ready: (PageSnapshot) -> Bool = { _ in true }
    ) async throws -> PageSnapshot {
        guard let scene else { throw XCTSkip("no scene to draw in") }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(
            rootView: view.ignoresSafeArea(edges: wholeScreen ? .all : [])
        )
        host.view.frame = window.bounds
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        var snapshot = try read(window)
        for _ in 0..<60 where !ready(snapshot) {
            try await Task.sleep(for: .milliseconds(50))
            snapshot = try read(window)
        }
        return snapshot
    }

    @MainActor
    private static func read(_ window: UIWindow) throws -> PageSnapshot {
        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.scale
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(
            bounds: window.bounds, format: format
        ).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let source = try XCTUnwrap(image.cgImage)
        let width = source.width, height = source.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return PageSnapshot(width: width, height: height, bytes: bytes)
    }

    /// Puts a plain picture where the feed looks first, at the size its box asks
    /// for, so a test needs no photo library.
    @MainActor
    static func store(
        _ colour: UIColor, as assetID: String, page: CGSize, pixels: CGSize,
        at picture: PagePicture, rightHalf: UIColor? = nil
    ) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: pixels, format: format).image {
            colour.setFill()
            $0.fill(CGRect(origin: .zero, size: pixels))
            rightHalf?.setFill()
            if rightHalf != nil {
                $0.fill(CGRect(
                    x: pixels.width / 2, y: 0, width: pixels.width / 2, height: pixels.height
                ))
            }
        }
        let scale = UITraitCollection.current.displayScale
        let size = picture.fetchedSize(on: PageSize(page))
        DisplayImageCache.shared.insert(
            image, assetID: assetID, deliveredAssetID: assetID,
            usedSiblingFallback: false,
            targetSize: CGSize(width: size.width * scale, height: size.height * scale),
            contentMode: .aspectFit
        )
    }
}
#endif
