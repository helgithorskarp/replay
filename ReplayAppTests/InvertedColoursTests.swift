import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// Smart Invert turns dark screens light and is meant to leave photographs
/// alone. The system cannot tell which is which here, so Replay says so.
///
/// A simulator inverts every view whatever it is told, so this only holds that
/// each screen has asked.
@MainActor
final class InvertedColoursTests: XCTestCase {
    private struct Feed: View {
        let model: AppModel
        let settingsOpen: Bool

        var body: some View {
            ReplayRootView()
                .sheet(isPresented: .constant(settingsOpen)) { SettingsView() }
                .environment(model)
        }
    }

    func testEveryScreenKeepsItsColours() async throws {
        let window = UIWindow(windowScene: try XCTUnwrap(PageSnapshot.scene))
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        let controller = UIHostingController(
            rootView: Feed(model: model, settingsOpen: true)
        )
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<50 where controller.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .seconds(1))
        let sheet = try XCTUnwrap(controller.presentedViewController)
        XCTAssertTrue(controller.view.accessibilityIgnoresInvertColors)
        XCTAssertTrue(sheet.view.accessibilityIgnoresInvertColors)
    }
}
