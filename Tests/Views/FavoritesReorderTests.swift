//
//  FavoritesReorderTests.swift
//  OuterViewTests
//

import Foundation
@testable import OuterView
import UIKit
import XCTest

final class FavoritesReorderTests: XCTestCase {
    private func makeIDs(_ count: Int) -> [UUID] {
        (0 ..< count).map { _ in UUID() }
    }

    func testCanBeginDragBounds() {
        XCTAssertTrue(FavoritesGridView.canBeginDrag(itemCount: 3, index: 0))
        XCTAssertTrue(FavoritesGridView.canBeginDrag(itemCount: 3, index: 2))
        XCTAssertFalse(FavoritesGridView.canBeginDrag(itemCount: 3, index: 3))
        XCTAssertFalse(FavoritesGridView.canBeginDrag(itemCount: 3, index: -1))
        XCTAssertFalse(FavoritesGridView.canBeginDrag(itemCount: 0, index: 0))
    }

    func testReorderedIDsForward() {
        let ids = makeIDs(4)
        let moved = FavoritesGridView.reorderedIDs(
            currentIDs: ids,
            draggedIDs: [ids[0]],
            destinationIndex: 2
        )
        XCTAssertEqual(moved, [ids[1], ids[2], ids[0], ids[3]])
    }

    func testReorderedIDsBackward() {
        let ids = makeIDs(4)
        let moved = FavoritesGridView.reorderedIDs(
            currentIDs: ids,
            draggedIDs: [ids[3]],
            destinationIndex: 0
        )
        XCTAssertEqual(moved, [ids[3], ids[0], ids[1], ids[2]])
    }

    func testReorderedIDsSameSpotReturnsUnchanged() {
        let ids = makeIDs(4)
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [ids[1]], destinationIndex: 1),
            ids
        )
    }

    func testReorderedIDsOutOfRangeClamps() {
        let ids = makeIDs(4)
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [ids[0]], destinationIndex: 99),
            [ids[1], ids[2], ids[3], ids[0]]
        )
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [ids[3]], destinationIndex: -5),
            [ids[3], ids[0], ids[1], ids[2]]
        )
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [UUID()], destinationIndex: 0),
            ids
        )
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [], destinationIndex: 0),
            ids
        )
    }

    func testReorderedIDsKeepsFirstDraggedID() {
        let ids = makeIDs(4)
        let single = FavoritesGridView.reorderedIDs(
            currentIDs: ids,
            draggedIDs: [ids[1]],
            destinationIndex: 0
        )
        let multi = FavoritesGridView.reorderedIDs(
            currentIDs: ids,
            draggedIDs: [ids[1], ids[2]],
            destinationIndex: 0
        )
        XCTAssertEqual(single, [ids[1], ids[0], ids[2], ids[3]])
        XCTAssertEqual(multi, single)
    }

    @MainActor
    func testApplyOrderedFavoritesMapping() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        for (index, title) in ["A", "B", "C"].enumerated() {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(title.lowercased())"))
            try store.add(
                title: title,
                url: url,
                isFavorite: true,
                addedDate: Date(timeIntervalSince1970: TimeInterval(index))
            )
        }
        let grid = FavoritesGridView(bookmarkStore: store)
        let initialIDs = grid.items.map(\.id)
        XCTAssertEqual(initialIDs.count, 3)
        let ordered = FavoritesGridView.reorderedIDs(
            currentIDs: initialIDs,
            draggedIDs: [initialIDs[0]],
            destinationIndex: 2
        )
        XCTAssertTrue(grid.applyOrderedFavorites(ordered))
        XCTAssertEqual(grid.items.map(\.id), ordered)
    }

    @MainActor
    func testApplyOrderedFavoritesMissingIDReturnsFalse() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        for (index, title) in ["A", "B", "C"].enumerated() {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(title.lowercased())"))
            try store.add(
                title: title,
                url: url,
                isFavorite: true,
                addedDate: Date(timeIntervalSince1970: TimeInterval(index))
            )
        }
        let grid = FavoritesGridView(bookmarkStore: store)
        let initialIDs = grid.items.map(\.id)
        XCTAssertEqual(initialIDs.count, 3)
        var bad = initialIDs
        bad[1] = UUID()
        XCTAssertFalse(grid.applyOrderedFavorites(bad))
        XCTAssertEqual(grid.items.map(\.id), initialIDs)
    }

    @MainActor
    func testStoreRoundTripReflectsReorder() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        for (index, title) in ["A", "B", "C"].enumerated() {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(title.lowercased())"))
            try store.add(
                title: title,
                url: url,
                isFavorite: true,
                addedDate: Date(timeIntervalSince1970: TimeInterval(index))
            )
        }
        let initialIDs = store.fetchFavorites().map(\.id)
        XCTAssertEqual(initialIDs.count, 3)

        let ordered = FavoritesGridView.reorderedIDs(
            currentIDs: initialIDs,
            draggedIDs: [initialIDs[0]],
            destinationIndex: 2
        )
        XCTAssertEqual(ordered, [initialIDs[1], initialIDs[2], initialIDs[0]])

        try store.reorderBookmarks(ordered)
        XCTAssertEqual(store.fetchFavorites().map(\.id), ordered)
    }

    @MainActor
    func testStartPageHostOwnsPressDragReorder() throws {
        let startView = try makeStartPageView()
        XCTAssertFalse((startView as Any) is UICollectionViewDragDelegate)
        XCTAssertFalse((startView as Any) is UICollectionViewDropDelegate)
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let grid = FavoritesGridView(bookmarkStore: store)
        XCTAssertTrue((grid as Any) is UICollectionViewDragDelegate)
        XCTAssertTrue((grid as Any) is UICollectionViewDropDelegate)
    }

    @MainActor
    func testStartPageCanBeginDragBounds() {
        XCTAssertTrue(FavoritesGridView.canBeginDrag(itemCount: 3, index: 0))
        XCTAssertTrue(FavoritesGridView.canBeginDrag(itemCount: 3, index: 2))
        XCTAssertFalse(FavoritesGridView.canBeginDrag(itemCount: 3, index: 3))
        XCTAssertFalse(FavoritesGridView.canBeginDrag(itemCount: 3, index: -1))
        XCTAssertFalse(FavoritesGridView.canBeginDrag(itemCount: 0, index: 0))
    }

    @MainActor
    func testStartPageReorderedIDsMatchesGrid() {
        let ids = makeIDs(4)
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [ids[0]], destinationIndex: 2),
            [ids[1], ids[2], ids[0], ids[3]]
        )
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [ids[3]], destinationIndex: 0),
            [ids[3], ids[0], ids[1], ids[2]]
        )
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [ids[0]], destinationIndex: 99),
            [ids[1], ids[2], ids[3], ids[0]]
        )
        XCTAssertEqual(
            FavoritesGridView.reorderedIDs(currentIDs: ids, draggedIDs: [UUID()], destinationIndex: 0),
            ids
        )
    }

    @MainActor
    func testStartPageApplyOrderedFavoritesMapping() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let urlA = try XCTUnwrap(URL(string: "https://example.com/a"))
        try store.add(title: "A", url: urlA, isFavorite: true, folderId: nil, sortOrder: 0)
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 1)
        let urlB = try XCTUnwrap(URL(string: "https://example.com/b"))
        try store.add(title: "B", url: urlB, isFavorite: true, folderId: nil, sortOrder: 2)
        let grid = FavoritesGridView(bookmarkStore: store)
        let typedItems: [FavoriteItem] = grid.items
        XCTAssertEqual(typedItems.map(\.id).count, 3)
        XCTAssertEqual(typedItems.map(\.title), ["A", "F", "B"])
        let initialIDs = typedItems.map(\.id)
        let ordered = FavoritesGridView.reorderedIDs(
            currentIDs: initialIDs,
            draggedIDs: [initialIDs[0]],
            destinationIndex: 2
        )
        XCTAssertTrue(grid.applyOrderedFavorites(ordered))
        XCTAssertEqual(grid.items.map(\.id), ordered)
        let folderID = folder.id
        XCTAssertTrue(ordered.contains(folderID))
    }

    @MainActor
    func testStartPageApplyOrderedFavoritesMissingIDReturnsFalse() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let urlA = try XCTUnwrap(URL(string: "https://example.com/a"))
        try store.add(title: "A", url: urlA, isFavorite: true, folderId: nil, sortOrder: 0)
        _ = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 1)
        let urlB = try XCTUnwrap(URL(string: "https://example.com/b"))
        try store.add(title: "B", url: urlB, isFavorite: true, folderId: nil, sortOrder: 2)
        let grid = FavoritesGridView(bookmarkStore: store)
        let typedItems: [FavoriteItem] = grid.items
        let initialIDs = typedItems.map(\.id)
        XCTAssertEqual(initialIDs.count, 3)
        var bad = initialIDs
        bad[1] = UUID()
        XCTAssertFalse(grid.applyOrderedFavorites(bad))
        XCTAssertEqual(grid.items.map(\.id), initialIDs)
    }

    @MainActor
    func testStartPagePersistedReorderRoundTrip() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let bookmarkStore = BookmarkStore(database: database)
        let historyStore = HistoryStore(database: database)
        let urlA = try XCTUnwrap(URL(string: "https://example.com/a"))
        try bookmarkStore.add(title: "A", url: urlA, isFavorite: true, folderId: nil, sortOrder: 0)
        _ = try bookmarkStore.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 1)
        let urlB = try XCTUnwrap(URL(string: "https://example.com/b"))
        try bookmarkStore.add(title: "B", url: urlB, isFavorite: true, folderId: nil, sortOrder: 2)
        let grid = FavoritesGridView(bookmarkStore: bookmarkStore)
        let typedItems: [FavoriteItem] = grid.items
        let initialIDs = typedItems.map(\.id)
        XCTAssertEqual(initialIDs.count, 3)
        let ordered = FavoritesGridView.reorderedIDs(
            currentIDs: initialIDs,
            draggedIDs: [initialIDs[0]],
            destinationIndex: 2
        )
        XCTAssertEqual(ordered, [initialIDs[1], initialIDs[2], initialIDs[0]])
        XCTAssertTrue(grid.applyOrderedFavorites(ordered))
        try bookmarkStore.reorderItems(ordered)
        grid.reload()
        XCTAssertEqual(grid.items.map(\.id), ordered)
        let viewModel = StartPageViewModel(bookmarkStore: bookmarkStore, historyStore: historyStore)
        XCTAssertEqual(viewModel.favoriteItems.map(\.id), ordered)
    }

    @MainActor
    private func makeStartPageView(titles: [String] = ["A", "B", "C"]) throws -> StartPageView {
        let database = try OuterViewDatabase(inMemory: true)
        let bookmarkStore = BookmarkStore(database: database)
        let historyStore = HistoryStore(database: database)
        for (index, title) in titles.enumerated() {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(title.lowercased())"))
            try bookmarkStore.add(
                title: title,
                url: url,
                isFavorite: true,
                addedDate: Date(timeIntervalSince1970: TimeInterval(index))
            )
        }
        let viewModel = StartPageViewModel(bookmarkStore: bookmarkStore, historyStore: historyStore)
        return StartPageView(viewModel: viewModel)
    }

    @MainActor
    func testFavoritesGridReloadUsesRootOnlyOrder() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        for (index, title) in ["A", "B", "C"].enumerated() {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(title.lowercased())"))
            try store.add(
                title: title,
                url: url,
                isFavorite: true,
                folderId: nil,
                sortOrder: index
            )
        }
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 3)
        for (index, title) in ["X", "Y"].enumerated() {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(title.lowercased())"))
            try store.add(
                title: title,
                url: url,
                isFavorite: true,
                folderId: folder.id,
                sortOrder: index
            )
        }
        let grid = FavoritesGridView(bookmarkStore: store)
        grid.reload()
        XCTAssertEqual(grid.items.map(\.title), ["A", "B", "C", "F"])
        XCTAssertFalse(grid.items.contains(where: { $0.title == "X" }))
    }

    @MainActor
    func testUniversalGridReorderRoundTrip() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        let urlA = try XCTUnwrap(URL(string: "https://example.com/a"))
        try store.add(title: "A", url: urlA, isFavorite: true, folderId: nil, sortOrder: 0)
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 1)
        let urlB = try XCTUnwrap(URL(string: "https://example.com/b"))
        try store.add(title: "B", url: urlB, isFavorite: true, folderId: nil, sortOrder: 2)

        let grid = FavoritesGridView(bookmarkStore: store)
        grid.reload()
        XCTAssertEqual(grid.items.map(\.title), ["A", "F", "B"])
        let initialIDs = grid.items.map(\.id)
        let folderID = folder.id
        let ordered = FavoritesGridView.reorderedIDs(
            currentIDs: initialIDs,
            draggedIDs: [folderID],
            destinationIndex: 0
        )
        XCTAssertEqual(ordered.first, folderID)
        XCTAssertTrue(grid.applyOrderedFavorites(ordered))
        XCTAssertEqual(grid.items.map(\.id), ordered)
        try store.reorderItems(ordered)
        grid.reload()
        XCTAssertEqual(grid.items.map(\.id), ordered)
        XCTAssertEqual(grid.items.map(\.title), ["F", "A", "B"])
    }
}
