// StartPage — Universal favorites parity across placements.

@testable import OuterView
import UIKit
import XCTest

@MainActor
final class UniversalFavoritesParityTests: XCTestCase {
    private func embeddedGrid(in startPage: StartPageView) throws -> FavoritesGridView {
        let found = allSubviews(of: startPage).compactMap { $0 as? FavoritesGridView }
        return try XCTUnwrap(found.first)
    }

    private func allSubviews(of view: UIView) -> [UIView] {
        var result: [UIView] = [view]
        for child in view.subviews {
            result.append(contentsOf: allSubviews(of: child))
        }
        return result
    }

    private func headerTitle(in startPage: StartPageView) throws -> String {
        let label = try XCTUnwrap(
            allSubviews(of: startPage).compactMap { $0 as? UILabel }.first {
                $0.accessibilityIdentifier == "StartPage.FavoritesHeader"
            }
        )
        return label.text ?? ""
    }

    private func makeSeededStore() throws -> (BookmarkStore, BookmarkFolder) {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let urlA = try XCTUnwrap(URL(string: "https://example.com/a"))
        try store.add(title: "A", url: urlA, isFavorite: true, folderId: nil, sortOrder: 0)
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 1)
        let urlB = try XCTUnwrap(URL(string: "https://example.com/b"))
        try store.add(title: "B", url: urlB, isFavorite: true, folderId: nil, sortOrder: 2)
        let urlX = try XCTUnwrap(URL(string: "https://example.com/x"))
        try store.add(title: "X", url: urlX, isFavorite: true, folderId: folder.id, sortOrder: 0)
        return (store, folder)
    }

    private func makeStartPage(store: BookmarkStore) throws -> StartPageView {
        let database = store.database
        let historyStore = HistoryStore(database: database)
        let viewModel = StartPageViewModel(bookmarkStore: store, historyStore: historyStore)
        return StartPageView(viewModel: viewModel)
    }

    func testNoBespokeGridDataSource() throws {
        let (store, _) = try makeSeededStore()
        let startPage = try makeStartPage(store: store)
        let grid = try embeddedGrid(in: startPage)
        XCTAssertFalse(grid.items.isEmpty)
        XCTAssertFalse((startPage as Any) is UICollectionViewDataSource)
        XCTAssertFalse((startPage as Any) is UICollectionViewDragDelegate)
        XCTAssertFalse((startPage as Any) is UICollectionViewDropDelegate)
        let collections = allSubviews(of: startPage).compactMap { $0 as? UICollectionView }
        XCTAssertFalse(collections.isEmpty)
        for collection in collections {
            if let dataSource = collection.dataSource {
                XCTAssertTrue(dataSource is FavoritesGridView)
            }
        }
    }

    func testStartPageEmbedsUniversalGridOrder() throws {
        let (store, _) = try makeSeededStore()
        let startPage = try makeStartPage(store: store)
        let embedded = try embeddedGrid(in: startPage)
        let editorGrid = FavoritesGridView(bookmarkStore: store)
        XCTAssertEqual(embedded.items.map(\.id), editorGrid.items.map(\.id))
        XCTAssertEqual(embedded.items.map(\.title), ["A", "F", "B"])
        XCTAssertEqual(editorGrid.items.map(\.title), ["A", "F", "B"])
        let compact = UITraitCollection(horizontalSizeClass: .compact)
        let regular = UITraitCollection(horizontalSizeClass: .regular)
        XCTAssertEqual(StartPageViewModel.columnCount(for: compact), 4)
        XCTAssertEqual(StartPageViewModel.columnCount(for: regular), 6)
        let expected = StartPageViewModel.sortedFavoriteItems(
            store.fetchFolders(parentId: nil, isFavorite: true).map(FavoriteItem.folder)
                + store.fetchFavorites(rootOnly: true).map(FavoriteItem.bookmark)
        )
        XCTAssertEqual(embedded.items.map(\.id), expected.map(\.id))
        XCTAssertEqual(editorGrid.items.map(\.id), expected.map(\.id))
    }

    func testFolderDrillParityBetweenStartPageAndEditor() throws {
        let (store, folder) = try makeSeededStore()
        let startPage = try makeStartPage(store: store)
        let embedded = try embeddedGrid(in: startPage)
        let editor = AddressEditorView()
        editor.chromePlacement = .regular
        editor.bindFavoritesStore(store)
        let editorGrid = try XCTUnwrap(editor.favoritesGridView)
        XCTAssertEqual(embedded.items.map(\.title), editorGrid.items.map(\.title))
        embedded.openFolder(folder)
        editorGrid.openFolder(folder)
        XCTAssertEqual(embedded.items.map(\.title), ["X"])
        XCTAssertEqual(editorGrid.items.map(\.title), ["X"])
        XCTAssertEqual(embedded.currentTitle, editorGrid.currentTitle)
        XCTAssertEqual(embedded.isAtRoot, editorGrid.isAtRoot)
        XCTAssertEqual(try headerTitle(in: startPage), "F")
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "F")
        XCTAssertFalse(editor.favoritesBackButton.isHidden)
        embedded.popFolder()
        editorGrid.popFolder()
        XCTAssertEqual(embedded.items.map(\.title), ["A", "F", "B"])
        XCTAssertEqual(editorGrid.items.map(\.title), ["A", "F", "B"])
        XCTAssertEqual(try headerTitle(in: startPage), "Favorites")
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "Favorites")
    }

    func testStartPageEmbeddedGridDoesNotScrollInternally() throws {
        let (store, _) = try makeSeededStore()
        let startPage = try makeStartPage(store: store)
        let grid = try embeddedGrid(in: startPage)
        let collection = try XCTUnwrap(
            grid.subviews.first(where: { $0 is UICollectionView }) as? UICollectionView
        )
        XCTAssertFalse(collection.isScrollEnabled)
        XCTAssertFalse(collection.alwaysBounceVertical)
        XCTAssertTrue(collection.dragInteractionEnabled)
    }

    func testStandaloneGridScrollsInternally() throws {
        let (store, _) = try makeSeededStore()
        let grid = FavoritesGridView(bookmarkStore: store)
        let collection = try XCTUnwrap(
            grid.subviews.first(where: { $0 is UICollectionView }) as? UICollectionView
        )
        XCTAssertTrue(collection.isScrollEnabled)
        XCTAssertTrue(collection.alwaysBounceVertical)
    }
}
