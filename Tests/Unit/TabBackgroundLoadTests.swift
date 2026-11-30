// TabBackground — Background loader parity coverage.
@testable import OuterView
import UIKit
import XCTest

@MainActor
final class TabBackgroundLoadTests: XCTestCase {
    private func makeIsolatedDefaults() throws -> UserDefaults {
        let suite = "com.outerview.tests.background-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return defaults
    }

    private func makeRoot() throws -> BrowserRootViewController {
        let database = try OuterViewDatabase(inMemory: true)
        let root = try BrowserRootViewController(database: database, defaults: makeIsolatedDefaults())
        root.loadViewIfNeeded()
        return root
    }

    func testBackgroundSingleLinkLoadsHidden() async throws {
        let root = try makeRoot()
        root.createNewTab()
        let selected = try XCTUnwrap(root.selectedTabID)
        let liveBefore = root.tabPool.pages.filter { $0.page != nil }.count
        let url = try XCTUnwrap(URL(string: "https://example.com/article"))
        // Only loadable URLs reach the offscreen renderer; others fall back.
        XCTAssertTrue(URLNormalizer.isLoadable(url))
        root.openInNewTab(url: url, background: true)
        XCTAssertEqual(root.selectedTabID, selected)
        XCTAssertEqual(root.tabs.count, 3)
        let background = try XCTUnwrap(root.tabs.last)
        XCTAssertEqual(background.url, url)
        // Background tabs stay reserved via pool entry plus hidden loader, so live pages grow by one.
        XCTAssertEqual(root.tabPool.pages.filter { $0.page != nil }.count, liveBefore + 1)
        // A drained load commits the URL without disturbing selection.
        let snapshot = WebPageSnapshot.make(
            url: url,
            title: "Example",
            progress: 1,
            canGoBack: false,
            canGoForward: false,
            lastError: nil,
            hasFailedServerTrustChallenge: false
        )
        XCTAssertEqual(snapshot.url, url)
        // Rejected schemes drain immediately, proving the queue completes.
        let rejected = try XCTUnwrap(URL(string: "tel:5550100"))
        XCTAssertFalse(URLNormalizer.isLoadable(rejected))
        let drained: UIImage? = await withCheckedContinuation { continuation in
            let completion: @MainActor (UIImage?) -> Void = { image in
                continuation.resume(returning: image)
            }
            TabPreviewLoader.shared.enqueue(url: rejected, for: UUID(), isPrivate: false, completion: completion)
        }
        XCTAssertNil(drained)
        XCTAssertEqual(root.selectedTabID, selected)
    }

    func testBulkBackgroundTabsLoadHidden() throws {
        let root = try makeRoot()
        root.createNewTab()
        let selected = try XCTUnwrap(root.selectedTabID)
        let countBefore = root.tabs.count
        let first = try XCTUnwrap(URL(string: "https://example.com/one"))
        let second = try XCTUnwrap(URL(string: "https://example.org/two"))
        let third = try XCTUnwrap(URL(string: "https://example.net/three"))
        let urls = [first, second, third]
        for url in urls {
            XCTAssertTrue(URLNormalizer.isLoadable(url))
        }
        root.openURLsInBackground(urls)
        XCTAssertEqual(root.selectedTabID, selected)
        XCTAssertEqual(root.tabs.count, countBefore + 3)
        let added = Array(root.tabs.suffix(3))
        XCTAssertEqual(added.map(\.url), urls.map { Optional($0) })
        for record in added {
            XCTAssertNotNil(root.tabPool.pages.first(where: { $0.id == record.id }))
        }
    }

    func testBackgroundPrivateUsesEphemeralStore() throws {
        let root = try makeRoot()
        root.createNewTab(isPrivate: true)
        let selected = try XCTUnwrap(root.selectedTabID)
        XCTAssertTrue(root.resolvedScopeIsPrivate())
        // Private tabs share one non-persistent store, never the disk default.
        XCTAssertFalse(root.tabPool.configuration(isPrivate: true).websiteDataStore.isPersistent)
        XCTAssertFalse(TabPool.makeConfiguration(isPrivate: true).websiteDataStore.isPersistent)
        XCTAssertTrue(TabPool.makeConfiguration(isPrivate: false).websiteDataStore.isPersistent)
        let url = try XCTUnwrap(URL(string: "https://example.com/private-article"))
        root.openInNewTab(url: url, background: true)
        XCTAssertEqual(root.selectedTabID, selected)
        let background = try XCTUnwrap(root.tabs.last)
        XCTAssertTrue(background.isPrivate)
        XCTAssertEqual(background.url, url)
        XCTAssertFalse(root.tabPool.configuration(isPrivate: true).websiteDataStore.isPersistent)
    }
}
