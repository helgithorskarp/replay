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
    private func keepsItsColours(_ screen: some View) throws -> Bool {
        let window = UIWindow(windowScene: try XCTUnwrap(PageSnapshot.scene))
        let controller = UIHostingController(rootView: screen)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        return controller.view.accessibilityIgnoresInvertColors
    }

    func testEveryScreenKeepsItsColours() throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        XCTAssertTrue(try keepsItsColours(ReplayRootView().environment(model)))
        XCTAssertTrue(try keepsItsColours(SettingsView().environment(model)))
        XCTAssertFalse(try keepsItsColours(Color.black), "the test can tell")
    }
}
