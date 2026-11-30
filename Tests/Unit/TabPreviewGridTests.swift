// TabOverview — Grid refresh coverage.
@testable import OuterView
import UIKit
import XCTest

@MainActor
final class TabPreviewGridTests: XCTestCase {
    private func makeItem(host: String?, title: String?, urlString: String? = nil) -> TabOverviewItem {
        let url = urlString.flatMap { URL(string: $0) }
        return TabOverviewItem(id: UUID(), title: title, host: host, url: url, isPrivate: false)
    }

    func testSetItemsRefreshesPreviews() {
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        let first = makeItem(host: "example.com", title: "First", urlString: "https://example.com/first")
        let second = makeItem(host: "example.org", title: "Second", urlString: "https://example.org/second")
        var callCount = 0
        var calledIDs: [UUID] = []
        overview.previewProvider = { id, completion in
            callCount += 1
            calledIDs.append(id)
            completion(TabPreviewStore.synthesizedPreview(host: nil, title: nil))
        }
        overview.setItems([first, second], selectedID: first.id)
        XCTAssertEqual(callCount, 2)
        XCTAssertEqual(Set(calledIDs), Set([first.id, second.id]))
        XCTAssertNotNil(overview.previewImage(for: first.id))
        XCTAssertNotNil(overview.previewImage(for: second.id))
        XCTAssertEqual(overview.visibleItems.count, 2)
    }

    func testAllVisibleCardsHaveImages() {
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        overview.previewProvider = { id, completion in
            let item = overview.allTabs.first(where: { $0.id == id })
            completion(TabPreviewStore.synthesizedPreview(host: item?.host, title: item?.title))
        }
        let empty = TabOverviewItem(id: UUID(), title: nil, host: nil, url: nil, isPrivate: false)
        let loaded = makeItem(host: "example.com", title: "Example", urlString: "https://example.com")
        overview.configure(tabs: [empty, loaded], selectedID: loaded.id, mode: .standard)
        XCTAssertEqual(overview.visibleItems.count, 2)
        for item in overview.visibleItems {
            XCTAssertNotNil(overview.previewImage(for: item.id))
        }
    }

    func testDragDefersReload() {
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        let item = makeItem(host: "example.com", title: "Example", urlString: "https://example.com")
        overview.configure(tabs: [item], selectedID: item.id, mode: .standard)
        overview.clearPreviews()
        XCTAssertNil(overview.previewImage(for: item.id))
        overview.isDragReordering = true
        overview.previewProvider = { _, completion in
            completion(TabPreviewStore.synthesizedPreview(host: "example.com", title: "Example"))
        }
        overview.requestPreviews()
        XCTAssertTrue(overview.pendingPreviewIDs.contains(item.id))
        XCTAssertNotNil(overview.previewImage(for: item.id))
    }
}
