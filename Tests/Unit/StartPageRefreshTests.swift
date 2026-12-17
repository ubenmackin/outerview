// Tests — Start page refresh plus snapshot history-recording coverage.

@testable import OuterView
import XCTest

@MainActor
final class StartPageRefreshTests: XCTestCase {
    private struct AttachedRoot {
        let root: BrowserRootViewController
        let historyStore: HistoryStore
        let startPage: StartPageView
    }

    private func makeAttachedRoot() throws -> AttachedRoot {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        TestWindow.attach(root)
        let historyStore = try XCTUnwrap(root.historyStore)
        let startPage = try XCTUnwrap(root.startPageView)
        return AttachedRoot(root: root, historyStore: historyStore, startPage: startPage)
    }

    func testUpdateStartPageContentRefetchesFavoritesAndRecents() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let rootVC = BrowserRootViewController(database: database)
        TestWindow.attach(rootVC)
        let startPage = try XCTUnwrap(rootVC.startPageView)
        XCTAssertTrue(startPage.viewModel.favorites.isEmpty)
        XCTAssertTrue(startPage.viewModel.recents.isEmpty)

        let bookmarkStore = try XCTUnwrap(rootVC.bookmarkStore)
        let historyStore = try XCTUnwrap(rootVC.historyStore)
        let favoriteA = try XCTUnwrap(URL(string: "https://example.com/a"))
        let favoriteB = try XCTUnwrap(URL(string: "https://example.com/b"))
        try bookmarkStore.upsertFavorite(url: favoriteA, title: "Example A")
        try bookmarkStore.upsertFavorite(url: favoriteB, title: "Example B")
        let historyA = try XCTUnwrap(URL(string: "https://example.com/history-a"))
        let historyB = try XCTUnwrap(URL(string: "https://example.org/history-b"))
        let historyC = try XCTUnwrap(URL(string: "https://example.net/history-c"))
        try historyStore.record(visit: PageVisit(url: historyA, title: "History A", visitedAt: Date(timeIntervalSince1970: 1)))
        try historyStore.record(visit: PageVisit(url: historyB, title: "History B", visitedAt: Date(timeIntervalSince1970: 2)))
        try historyStore.record(visit: PageVisit(url: historyC, title: "History C", visitedAt: Date(timeIntervalSince1970: 3)))

        rootVC.updateStartPageContent()

        let favorites = startPage.viewModel.favorites
        XCTAssertEqual(favorites.count, 2)
        XCTAssertEqual(Set(favorites.map(\.url)), [favoriteA, favoriteB])
        let recents = startPage.viewModel.recents
        XCTAssertEqual(recents.map(\.url), [historyC, historyB, historyA])
        XCTAssertFalse(startPage.viewModel.isFavoritesEmpty)
        XCTAssertFalse(startPage.viewModel.isRecentsEmpty)
    }

    func testEmptyStoresRenderEmptyState() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let rootVC = BrowserRootViewController(database: database)
        TestWindow.attach(rootVC)
        let startPage = try XCTUnwrap(rootVC.startPageView)

        rootVC.updateStartPageContent()

        XCTAssertTrue(startPage.viewModel.favorites.isEmpty)
        XCTAssertTrue(startPage.viewModel.recents.isEmpty)
        XCTAssertTrue(startPage.viewModel.isFavoritesEmpty)
        XCTAssertTrue(startPage.viewModel.isRecentsEmpty)
    }

    func testUnfinishedRedirectSnapshotsNeverRecordHistory() throws {
        let attached = try makeAttachedRoot()
        let root = attached.root
        let tabID = try XCTUnwrap(root.selectedTabID)
        let wrapperURL = try XCTUnwrap(URL(string: "https://app.link.reddit.com/r/example"))
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: wrapperURL,
                title: "Reddit wrapper",
                progress: 0.4,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false
            ),
            for: tabID
        )
        root.handleSnapshot(
            WebPageSnapshot.make(
                url: finalURL,
                title: "Actual Page",
                progress: 0.4,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false
            ),
            for: tabID
        )

        XCTAssertTrue(attached.historyStore.fetchAll().isEmpty)
        XCTAssertTrue(attached.startPage.viewModel.recents.isEmpty)
        XCTAssertEqual(root.tabs.first(where: { $0.id == tabID })?.url, finalURL)
    }

    func testFinishedSnapshotRecordsFinalURLTitleAndRefreshesRecents() throws {
        let attached = try makeAttachedRoot()
        let root = attached.root
        let tabID = try XCTUnwrap(root.selectedTabID)
        let wrapperURL = try XCTUnwrap(URL(string: "https://app.link.reddit.com/r/example"))
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: wrapperURL,
                title: "Reddit wrapper",
                progress: 0.4,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false
            ),
            for: tabID
        )
        root.handleSnapshot(
            WebPageSnapshot.make(
                url: finalURL,
                title: "Actual Page",
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )

        let history = attached.historyStore.fetchAll()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.url, finalURL)
        XCTAssertEqual(history.first?.title, "Actual Page")
        XCTAssertEqual(attached.startPage.viewModel.recents.first?.url, finalURL)
        XCTAssertEqual(attached.startPage.viewModel.recents.first?.title, "Actual Page")
    }

    func testFinishedSnapshotRecordsVisitEvenWhenTabRecordAlreadyMatches() throws {
        let attached = try makeAttachedRoot()
        let root = attached.root
        let tabID = try XCTUnwrap(root.selectedTabID)
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))

        // Simulate a restored/background-resolved tab whose record already matches.
        let record = try XCTUnwrap(root.tabs.first(where: { $0.id == tabID }))
        record.url = finalURL
        record.title = "Final"

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: finalURL,
                title: "Final",
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )

        let history = attached.historyStore.fetchAll()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.url, finalURL)
        XCTAssertEqual(history.first?.title, "Final")
    }

    func testTitleOnlyChangeAfterFinishRefreshesNewestRowWithoutDuplicating() throws {
        let attached = try makeAttachedRoot()
        let root = attached.root
        let tabID = try XCTUnwrap(root.selectedTabID)
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: finalURL,
                title: nil,
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )
        var history = attached.historyStore.fetchAll()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.title, "www.reddit.com")

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: finalURL,
                title: "Late Title",
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )
        history = attached.historyStore.fetchAll()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.title, "Late Title")

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: finalURL,
                title: "Late Title",
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )
        history = attached.historyStore.fetchAll()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.title, "Late Title")
    }

    func testPrivateFinishedSnapshotDoesNotRecordHistory() throws {
        let attached = try makeAttachedRoot()
        let root = attached.root
        root.createNewTab(isPrivate: true)
        let tabID = try XCTUnwrap(root.selectedTabID)
        let finalURL = try XCTUnwrap(URL(string: "https://www.reddit.com/r/example/comments/1"))

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: finalURL,
                title: "Actual Page",
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )

        XCTAssertTrue(attached.historyStore.fetchAll().isEmpty)
    }

    func testErroredFinishedSnapshotDoesNotRecordHistory() throws {
        let attached = try makeAttachedRoot()
        let root = attached.root
        let tabID = try XCTUnwrap(root.selectedTabID)
        let validURL = try XCTUnwrap(URL(string: "https://example.com/error"))
        let fileURL = try XCTUnwrap(URL(string: "file:///tmp/x"))

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: validURL,
                title: "Timed Out",
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: "The request timed out.",
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )
        XCTAssertTrue(attached.historyStore.fetchAll().isEmpty)

        root.handleSnapshot(
            WebPageSnapshot.make(
                url: fileURL,
                title: "Local File",
                progress: 1,
                canGoBack: false,
                canGoForward: false,
                lastError: nil,
                hasFailedServerTrustChallenge: false,
                didFinishNavigation: true
            ),
            for: tabID
        )
        XCTAssertTrue(attached.historyStore.fetchAll().isEmpty)
    }
}
