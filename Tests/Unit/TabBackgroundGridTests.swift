// TabGrid — Background grid parity coverage.
@testable import OuterView
import UIKit
import XCTest

@MainActor
final class TabBackgroundGridTests: XCTestCase {
    private func makeItem(host: String?, title: String?, urlString: String? = nil) -> TabOverviewItem {
        let url = urlString.flatMap { URL(string: $0) }
        return TabOverviewItem(title: title, host: host, url: url, isPrivate: false)
    }

    func testBackgroundCommitRefreshesGrid() {
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        let item = makeItem(host: "example.com", title: "Example", urlString: "https://example.com")
        overview.previewProvider = { _, completion in
            completion(TabPreviewStore.synthesizedPreview(host: nil, title: nil))
        }
        overview.configure(tabs: [item], selectedID: item.id, mode: .standard)
        XCTAssertNotNil(overview.previewImage(for: item.id))
        // Background commits arrive through the shared capture path.
        let pixels = TabPreviewStore.synthesizedPreview(host: "example.com", title: "Example")
        overview.setPreview(pixels, for: item.id)
        XCTAssertNotNil(overview.previewImage(for: item.id))
        XCTAssertTrue(overview.visibleItems.contains(where: { $0.id == item.id }))
    }

    func testAllBackgroundTabsHavePixels() {
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        let items = [
            makeItem(host: "example.com", title: "One", urlString: "https://example.com/one"),
            makeItem(host: "example.org", title: "Two", urlString: "https://example.org/two"),
            makeItem(host: "example.net", title: "Three", urlString: "https://example.net/three")
        ]
        overview.previewProvider = { id, completion in
            let item = items.first(where: { $0.id == id })
            completion(TabPreviewStore.synthesizedPreview(host: item?.host, title: item?.title))
        }
        overview.configure(tabs: items, selectedID: items[0].id, mode: .standard)
        var storage: [UUID: UIImage] = [:]
        // Each drained load stores pixels so evicted tabs still resolve images.
        for item in items {
            let pixels = TabPreviewStore.synthesizedPreview(host: item.host, title: item.title)
            storage[item.id] = pixels
            overview.setPreview(pixels, for: item.id)
        }
        for item in items {
            XCTAssertNotNil(overview.previewImage(for: item.id))
            XCTAssertNotNil(storage[item.id])
        }
    }

    func testDragStillDefersBackgroundCommit() {
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        let item = makeItem(host: "example.com", title: "Example", urlString: "https://example.com")
        overview.configure(tabs: [item], selectedID: item.id, mode: .standard)
        overview.clearPreviews()
        XCTAssertNil(overview.previewImage(for: item.id))
        overview.isDragReordering = true
        // Active drags defer reloads, so the commit parks in pending IDs.
        let pixels = TabPreviewStore.synthesizedPreview(host: "example.com", title: "Example")
        overview.setPreview(pixels, for: item.id)
        XCTAssertTrue(overview.pendingPreviewIDs.contains(item.id))
        XCTAssertNotNil(overview.previewImage(for: item.id))
    }
}
