//
//  AddressEditorFavoritesOrderTests.swift
//  OuterViewTests
//

import Foundation
@testable import OuterView
import XCTest

final class AddressEditorFavoritesOrderTests: XCTestCase {
    @MainActor
    private func makeStore() throws -> (OuterViewDatabase, BookmarkStore) {
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        return (database, store)
    }

    @MainActor
    func testEditorFavoritesUseRootOnlyOrder() throws {
        let (_, store) = try makeStore()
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
        let ordered = StartPageViewModel.sortedFavorites(store.fetchFavorites(rootOnly: true)).map(\.title)
        XCTAssertEqual(ordered, ["A", "B", "C"])
        XCTAssertFalse(ordered.contains("X"))
        XCTAssertFalse(ordered.contains("Y"))
    }

    @MainActor
    func testEditorExcludesNestedFavorites() throws {
        let (_, store) = try makeStore()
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
        XCTAssertEqual(store.fetchFavorites().count, 5)
        XCTAssertEqual(store.fetchFavorites(rootOnly: true).count, 3)
    }

    @MainActor
    func testEditorPopoverShowsFoldersAndDrills() throws {
        let (_, store) = try makeStore()
        let urlA = try XCTUnwrap(URL(string: "https://example.com/a"))
        try store.add(title: "A", url: urlA, isFavorite: true, folderId: nil, sortOrder: 0)
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 1)
        let urlX = try XCTUnwrap(URL(string: "https://example.com/x"))
        try store.add(title: "X", url: urlX, isFavorite: true, folderId: folder.id, sortOrder: 0)
        let urlY = try XCTUnwrap(URL(string: "https://example.com/y"))
        try store.add(title: "Y", url: urlY, isFavorite: true, folderId: folder.id, sortOrder: 1)
        let editor = AddressEditorView()
        editor.chromePlacement = .regular
        editor.bindFavoritesStore(store)
        let grid = try XCTUnwrap(editor.favoritesGridView)
        XCTAssertEqual(grid.items.map(\.title), ["A", "F"])
        var selected: URL?
        editor.onSelectFavorite = { selected = $0 }
        grid.onOpenBookmark?(urlA)
        XCTAssertEqual(selected, urlA)
        grid.openFolder(folder)
        XCTAssertEqual(grid.items.map(\.title), ["X", "Y"])
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "F")
        XCTAssertFalse(editor.favoritesBackButton.isHidden)
        editor.favoritesBackButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(grid.items.map(\.title), ["A", "F"])
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "Favorites")
        XCTAssertTrue(editor.favoritesBackButton.isHidden)
        XCTAssertNotNil(grid.folderContextMenu(for: folder))
    }

    @MainActor
    func testEditorBackVisibility() throws {
        let (_, store) = try makeStore()
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 0)
        let editor = AddressEditorView()
        editor.chromePlacement = .regular
        editor.bindFavoritesStore(store)
        let grid = try XCTUnwrap(editor.favoritesGridView)
        XCTAssertTrue(editor.favoritesBackButton.isHidden)
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "Favorites")
        grid.openFolder(folder)
        XCTAssertFalse(editor.favoritesBackButton.isHidden)
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "F")
        grid.popFolder()
        XCTAssertTrue(editor.favoritesBackButton.isHidden)
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "Favorites")
    }

    @MainActor
    func testEditorPopoverReorderSync() throws {
        let (_, store) = try makeStore()
        for (index, title) in ["A", "B"].enumerated() {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(title.lowercased())"))
            try store.add(title: title, url: url, isFavorite: true, folderId: nil, sortOrder: index)
        }
        let folder = try store.createFolder(title: "F", parentId: nil, isFavorite: true, sortOrder: 2)
        let editor = AddressEditorView()
        editor.chromePlacement = .regular
        editor.bindFavoritesStore(store)
        let grid = try XCTUnwrap(editor.favoritesGridView)
        XCTAssertEqual(grid.items.map(\.title), ["A", "B", "F"])
        let currentIDs = grid.items.map(\.id)
        let reordered = FavoritesGridView.reorderedIDs(
            currentIDs: currentIDs,
            draggedIDs: [currentIDs[0]],
            destinationIndex: currentIDs.count
        )
        XCTAssertEqual(reordered, [currentIDs[1], currentIDs[2], currentIDs[0]])
        try store.reorderItems(reordered)
        editor.reloadFavorites()
        XCTAssertEqual(editor.favoritesGridView?.items.map(\.id), reordered)
        XCTAssertEqual(editor.favoritesGridView?.items.map(\.title), ["B", "F", "A"])
        XCTAssertTrue(editor.favoritesGridView?.items.contains(where: { $0.id == folder.id }) ?? false)
    }

    @MainActor
    func testEditorPopoverEmptyFolderKeepsSuggestions() throws {
        let (_, store) = try makeStore()
        let folder = try store.createFolder(title: "Empty", parentId: nil, isFavorite: true, sortOrder: 0)
        let editor = AddressEditorView()
        editor.chromePlacement = .regular
        editor.bindFavoritesStore(store)
        let grid = try XCTUnwrap(editor.favoritesGridView)
        grid.openFolder(folder)
        XCTAssertTrue(grid.items.isEmpty)
        XCTAssertEqual(editor.favoritesHeaderLabel.text, "Empty")
        XCTAssertFalse(editor.favoritesBackButton.isHidden)
        editor.setSuggestions([Suggestion(kind: .search(query: "hello"))])
        XCTAssertTrue(editor.areSuggestionsVisible)
        XCTAssertFalse(editor.areFavoritesVisible)
        editor.setSuggestions([])
        editor.reloadFavorites()
        XCTAssertTrue(editor.areFavoritesVisible)
    }
}
