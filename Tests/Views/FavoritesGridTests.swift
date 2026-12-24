//
//  FavoritesGridTests.swift
//  OuterView
//

import CoreGraphics
import Foundation
@testable import OuterView
import UIKit
import XCTest

final class FavoritesGridTests: XCTestCase {
    func testItemSizeOuterPortraitFourColumns() {
        let size = FavoritesGridView.itemSize(forContentWidth: 434, columns: 4)
        XCTAssertEqual(size, CGSize(width: 96, height: 132))
    }

    func testItemSizeInnerLandscapeSixColumns() {
        let size = FavoritesGridView.itemSize(forContentWidth: 919, columns: 6)
        XCTAssertEqual(size, CGSize(width: 139, height: 175))
    }

    func testItemSizeDoesNotClampNarrowWidths() {
        let narrow = FavoritesGridView.itemSize(forContentWidth: 100, columns: 4)
        XCTAssertEqual(narrow, CGSize(width: 13, height: 49))

        let singleColumnNarrow = FavoritesGridView.itemSize(forContentWidth: 50, columns: 1)
        XCTAssertEqual(singleColumnNarrow, CGSize(width: 50, height: 86))
    }

    func testItemSizeFitsFourColumnsAtOuterPortraitWidth() {
        let size = FavoritesGridView.itemSize(forContentWidth: 318, columns: 4)
        XCTAssertEqual(size, CGSize(width: 67, height: 103))
        XCTAssertLessThanOrEqual(4 * size.width + 48 + 32, 350)
    }

    func testItemSizeFitsFourColumnsAtPhoneWidth() {
        let size = FavoritesGridView.itemSize(forContentWidth: 329, columns: 4)
        XCTAssertEqual(size, CGSize(width: 70, height: 106))
        XCTAssertLessThanOrEqual(4 * size.width + 48 + 32, 361)
    }

    func testItemSizeDegenerateWidthStaysPositive() {
        let zeroWidth = FavoritesGridView.itemSize(forContentWidth: 0, columns: 4)
        XCTAssertEqual(zeroWidth, CGSize(width: 1, height: 37))

        let zeroColumns = FavoritesGridView.itemSize(forContentWidth: 100, columns: 0)
        XCTAssertEqual(zeroColumns, CGSize(width: 100, height: 136))
    }

    @MainActor
    func testFavoriteTileIconFillsCellWidth() throws {
        let cell = FavoriteTileCell(frame: CGRect(x: 0, y: 0, width: 67, height: 103))
        cell.layoutIfNeeded()
        let iconView = try XCTUnwrap(cell.contentView.subviews.first as? UIImageView)
        XCTAssertEqual(iconView.frame.width, 67)
        XCTAssertEqual(iconView.frame.height, 67)
    }

    func testItemSizeHeightEqualsWidthPlus36() {
        let widths: [CGFloat] = [200, 434, 600, 919]
        let columns = [2, 4, 4, 6]
        for (width, column) in zip(widths, columns) {
            let size = FavoritesGridView.itemSize(forContentWidth: width, columns: column)
            XCTAssertEqual(size.height, size.width + 36)
        }
    }

    @MainActor
    func testAttachedGridBouncesVertically() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let grid = FavoritesGridView(bookmarkStore: store)
        grid.frame = TestWindow.defaultFrame
        TestWindow.attach(grid)

        let collectionView = try XCTUnwrap(
            grid.subviews.first(where: { $0 is UICollectionView }) as? UICollectionView
        )
        XCTAssertTrue(collectionView.alwaysBounceVertical)
    }

    @MainActor
    func testAttachedGridRecomputesTileSize() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let grid = FavoritesGridView(bookmarkStore: store)
        grid.frame = TestWindow.defaultFrame
        TestWindow.attach(grid)
        grid.layoutIfNeeded()

        let collectionView = try XCTUnwrap(
            grid.subviews.first(where: { $0 is UICollectionView }) as? UICollectionView
        )
        let layout = try XCTUnwrap(collectionView.collectionViewLayout as? UICollectionViewFlowLayout)
        let columns = StartPageViewModel.columnCount(for: grid.traitCollection)
        let expected = FavoritesGridView.itemSize(
            forContentWidth: grid.bounds.width - 32,
            columns: columns
        )
        XCTAssertEqual(layout.itemSize, expected)
    }

    @MainActor
    func testUniversalGridShowsFoldersInRootOrder() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let urlA = try XCTUnwrap(URL(string: "https://example.com/a"))
        try store.add(title: "A", url: urlA, isFavorite: true, folderId: nil, sortOrder: 0)
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 1)
        let urlB = try XCTUnwrap(URL(string: "https://example.com/b"))
        try store.add(title: "B", url: urlB, isFavorite: true, folderId: nil, sortOrder: 2)
        let urlX = try XCTUnwrap(URL(string: "https://example.com/x"))
        try store.add(title: "X", url: urlX, isFavorite: true, folderId: folder.id, sortOrder: 0)

        let grid = FavoritesGridView(bookmarkStore: store)
        grid.reload()

        XCTAssertTrue(grid.isAtRoot)
        XCTAssertEqual(grid.currentTitle, "Favorites")
        let fetchedFolders = store.fetchFolders(parentId: nil, isFavorite: true)
        let fetchedBookmarks = store.fetchFavorites(rootOnly: true)
        let expected = StartPageViewModel.sortedFavoriteItems(
            fetchedFolders.map(FavoriteItem.folder) + fetchedBookmarks.map(FavoriteItem.bookmark)
        )
        XCTAssertEqual(grid.items.map(\.id), expected.map(\.id))
        XCTAssertEqual(grid.items.map(\.title), ["A", "F", "B"])

        let collectionView = try XCTUnwrap(
            grid.subviews.first(where: { $0 is UICollectionView }) as? UICollectionView
        )
        let folderIndex = try XCTUnwrap(grid.items.firstIndex(where: { $0.id == folder.id }))
        let cell = try XCTUnwrap(
            grid.collectionView(collectionView, cellForItemAt: IndexPath(item: folderIndex, section: 0))
                as? FavoriteTileCell
        )
        XCTAssertEqual(cell.accessibilityIdentifier, "StartPage.Folder.F")
        XCTAssertTrue(cell.accessibilityLabel?.contains("folder") ?? false)

        grid.openFolder(folder)
        XCTAssertFalse(grid.isAtRoot)
        XCTAssertEqual(grid.currentTitle, "F")
        XCTAssertEqual(grid.items.map(\.title), ["X"])

        grid.popFolder()
        XCTAssertTrue(grid.isAtRoot)
        XCTAssertEqual(grid.currentTitle, "Favorites")
        XCTAssertEqual(grid.items.map(\.title), ["A", "F", "B"])
    }
}
