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
}
