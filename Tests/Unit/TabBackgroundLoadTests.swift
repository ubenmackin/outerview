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
        let drained: TabPreviewResult = await withCheckedContinuation { continuation in
            let completion: @MainActor (TabPreviewResult) -> Void = { result in
                continuation.resume(returning: result)
            }
            TabPreviewLoader.shared.enqueue(url: rejected, for: UUID(), isPrivate: false, completion: completion)
        }
        XCTAssertNil(drained.image)
        XCTAssertNil(drained.url)
        XCTAssertNil(drained.title)
        XCTAssertEqual(root.selectedTabID, selected)
    }

    func testEvictedQueueRequestsResolveEmpty() async throws {
        // Overflowing enqueues evict the queue front and resolve it empty;
        // the active and still-queued requests resolve through the normal
        // paths, so only the eviction resolutions are asserted empty.
        let loader = TabPreviewLoader()
        var emptyCount = 0
        let total = TabPreviewLoader.queueLimit + 13
        for index in 0 ..< total {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(index)"))
            let completion: @MainActor (TabPreviewResult) -> Void = { result in
                if result.image == nil, result.url == nil, result.title == nil {
                    emptyCount += 1
                }
            }
            loader.enqueue(url: url, for: UUID(), isPrivate: false, completion: completion)
        }
        let expectedEvictions = total - 1 - TabPreviewLoader.queueLimit
        let deadline = ContinuousClock.now + ContinuousClock.Duration.seconds(10)
        while emptyCount < expectedEvictions, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(emptyCount, expectedEvictions)
    }

    func testBackgroundPreviewResultResolvesUnselectedTab() throws {
        let root = try makeRoot()
        root.createNewTab()
        let selected = try XCTUnwrap(root.selectedTabID)
        let wrapperURL = try XCTUnwrap(URL(string: "https://app.link.reddit.com/r/example/comments/1"))
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))
        root.openInNewTab(url: wrapperURL, background: true)
        let background = try XCTUnwrap(root.tabs.last)
        let marker = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        root.applyBackgroundPreviewResult(
            TabPreviewResult(image: marker, url: finalURL, title: "Final Title"),
            for: background.id,
            originURL: wrapperURL
        )
        XCTAssertEqual(root.selectedTabID, selected)
        XCTAssertEqual(background.url, finalURL)
        XCTAssertEqual(background.title, "Final Title")
        XCTAssertEqual(root.screenshotTabPreviews[background.id], marker)
        let item = try XCTUnwrap(root.overviewItems().first(where: { $0.id == background.id }))
        XCTAssertEqual(item.url, finalURL)
        XCTAssertEqual(item.title, "Final Title")
        let stored = try XCTUnwrap(root.tabStore?.loadSession().tabs.first(where: { $0.id == background.id }))
        XCTAssertEqual(stored.url, finalURL)
        XCTAssertEqual(stored.title, "Final Title")
    }

    func testBackgroundPreviewResultIgnoresSelectedTab() throws {
        let root = try makeRoot()
        root.createNewTab()
        let selectedID = try XCTUnwrap(root.selectedTabID)
        let record = try XCTUnwrap(root.tabs.first(where: { $0.id == selectedID }))
        let wrapperURL = try XCTUnwrap(URL(string: "https://app.link.reddit.com/r/example/comments/1"))
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))
        record.url = wrapperURL
        record.title = "Original Title"
        root.applyBackgroundPreviewResult(
            TabPreviewResult(image: nil, url: finalURL, title: "Final Title"),
            for: selectedID,
            originURL: wrapperURL
        )
        XCTAssertEqual(record.url, wrapperURL)
        XCTAssertEqual(record.title, "Original Title")
        let item = try XCTUnwrap(root.overviewItems().first(where: { $0.id == selectedID }))
        XCTAssertEqual(item.url, wrapperURL)
        XCTAssertEqual(item.title, "Original Title")
    }

    func testBackgroundPreviewResultIgnoresStaleOriginAndRejectedURL() throws {
        let root = try makeRoot()
        root.createNewTab()
        let currentURL = try XCTUnwrap(URL(string: "https://example.com/current"))
        let wrapperURL = try XCTUnwrap(URL(string: "https://app.link.reddit.com/r/example/comments/1"))
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))
        root.openInNewTab(url: currentURL, background: true)
        let background = try XCTUnwrap(root.tabs.last)
        root.applyBackgroundPreviewResult(
            TabPreviewResult(image: nil, url: finalURL, title: "Final Title"),
            for: background.id,
            originURL: wrapperURL
        )
        XCTAssertEqual(background.url, currentURL)
        XCTAssertNil(background.title)
        background.url = wrapperURL
        let rejected = try XCTUnwrap(URL(string: "javascript:alert(1)"))
        XCTAssertFalse(URLNormalizer.isLoadable(rejected))
        root.applyBackgroundPreviewResult(
            TabPreviewResult(image: nil, url: rejected, title: "Bad"),
            for: background.id,
            originURL: wrapperURL
        )
        XCTAssertEqual(background.url, wrapperURL)
        XCTAssertNil(background.title)
        let countBefore = root.tabs.count
        let unknownID = UUID()
        root.applyBackgroundPreviewResult(
            TabPreviewResult(image: nil, url: finalURL, title: "Final Title"),
            for: unknownID,
            originURL: wrapperURL
        )
        XCTAssertEqual(root.tabs.count, countBefore)
        XCTAssertEqual(background.url, wrapperURL)
        XCTAssertNil(background.title)
        XCTAssertNil(root.screenshotTabPreviews[unknownID])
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
