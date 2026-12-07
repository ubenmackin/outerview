// RootView — Outer-landscape chrome reserves plus pill clearance.
import CoreGraphics
@testable import OuterView
import UIKit
import XCTest

final class OuterLandscapeChromeTests: XCTestCase {
    func testOuterLandscapeOcclusionRectAtBottom() {
        let bounds = CGRect(x: 0, y: 0, width: 678, height: 466)
        let rect = BrowserRootViewController.outerOcclusionRect(bounds: bounds, safeAreaTop: 0, safeAreaBottom: 84)
        XCTAssertEqual(rect.minY, 292)
        XCTAssertEqual(rect.maxY, 466)
        XCTAssertEqual(rect, CGRect(x: 594, y: 292, width: 84, height: 174))
    }

    func testOuterLandscapeOcclusionRectAtTop() {
        let bounds = CGRect(x: 0, y: 0, width: 678, height: 466)
        let rect = BrowserRootViewController.outerOcclusionRect(bounds: bounds, safeAreaTop: 84, safeAreaBottom: 21)
        XCTAssertEqual(rect.minY, 0)
        XCTAssertEqual(rect.maxY, 174)
        // Zero bottom inset keeps the same top rect.
        let zeroBottom = BrowserRootViewController.outerOcclusionRect(bounds: bounds, safeAreaTop: 84, safeAreaBottom: 0)
        XCTAssertEqual(zeroBottom.minY, 0)
        XCTAssertEqual(zeroBottom.maxY, 174)
    }

    func testOuterLandscapeBottomReserve() {
        XCTAssertEqual(SideRailView.bottomReserve(safeAreaBottom: 0, isCameraAtBottom: true), 88)
        XCTAssertEqual(SideRailView.bottomReserve(safeAreaBottom: 34, isCameraAtBottom: false), 38)
    }

    func testOuterLandscapeCameraAtBottom() {
        let landscape = CGRect(x: 0, y: 0, width: 678, height: 466)
        XCTAssertTrue(SideRailView.isCameraAtBottom(bounds: landscape, safeAreaTop: 0, safeAreaBottom: 84))
        XCTAssertFalse(SideRailView.isCameraAtBottom(bounds: landscape, safeAreaTop: 84, safeAreaBottom: 21))
        let portrait = CGRect(x: 0, y: 0, width: 466, height: 678)
        XCTAssertFalse(SideRailView.isCameraAtBottom(bounds: portrait, safeAreaTop: 0, safeAreaBottom: 34))
    }

    func testOuterLandscapeTopReserve() {
        XCTAssertEqual(SideRailView.topReserve(safeAreaTop: 0, reservedMaxY: 174, isCameraAtBottom: true), 12)
        XCTAssertEqual(SideRailView.topReserve(safeAreaTop: 0, reservedMaxY: 174, isCameraAtBottom: false), 186)
    }

    func testOuterLandscapePillTrailingClearance() {
        // Pill parks clear of the status column plus its leading gap.
        XCTAssertEqual(SideRailView.effectiveTrailingColumn(safeAreaRight: 0) + 16, 100)
        XCTAssertEqual(SideRailView.effectiveTrailingColumn(safeAreaRight: 84) + 16, 100)
        XCTAssertEqual(SideRailView.effectiveTrailingColumn(safeAreaRight: 21) + 16, 100)
    }
}
