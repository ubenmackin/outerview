// Favorites — Universal folder-aware favorites grid.

import os
import UIKit

/// Universal favorites grid showing folders plus bookmarks in shared order.
@MainActor
final class FavoritesGridView: UIView {
    var onOpenBookmark: (@MainActor (URL) -> Void)?
    var onDeleteItem: (@MainActor (UUID) -> Void)?
    var onOpenInNewTab: (@MainActor (URL) -> Void)?
    var onOpenURLsInBackground: (@MainActor ([URL]) -> Void)?
    var onOpenURLsInTabGroup: (@MainActor ([URL], TabGroup) -> Void)?
    var onOpenURLsInNewTabGroup: (@MainActor ([URL], String) -> Void)?
    var onRequestEdit: (@MainActor (BookmarkEditorTarget) -> Void)?
    var tabGroupsProvider: (@MainActor () -> [TabGroup])?
    var onNavigationChange: (@MainActor () -> Void)?

    private let bookmarkStore: BookmarkStore
    private let isCollectionScrollEnabled: Bool
    private(set) var items: [FavoriteItem] = []
    private(set) var folderStack: [BookmarkFolder] = []
    private(set) var currentFolder: BookmarkFolder?

    var isAtRoot: Bool {
        folderStack.isEmpty
    }

    var currentTitle: String {
        currentFolder?.title ?? "Favorites"
    }

    private let collectionView: UICollectionView
    private let flowLayout: UICollectionViewFlowLayout
    private let emptyLabel = UILabel()

    nonisolated static func itemSize(forContentWidth width: CGFloat, columns: Int) -> CGSize {
        let count = max(1, columns)
        let totalSpacing = CGFloat(max(count - 1, 0)) * 16
        let raw = floor((width - totalSpacing) / CGFloat(count))
        // No minimum-tile clamp: a tile wider than one column's share wraps the row to fewer columns.
        let side = max(1, raw)
        return CGSize(width: side, height: side + 36)
    }

    nonisolated static func canBeginDrag(itemCount: Int, index: Int) -> Bool {
        index >= 0 && index < itemCount
    }

    nonisolated static func reorderedIDs(
        currentIDs: [UUID],
        draggedIDs: [UUID],
        destinationIndex: Int
    ) -> [UUID] {
        guard !currentIDs.isEmpty,
              let draggedID = draggedIDs.first,
              let from = currentIDs.firstIndex(of: draggedID)
        else { return currentIDs }
        let clamped = min(max(destinationIndex, 0), currentIDs.count - 1)
        guard from != clamped else { return currentIDs }
        var result = currentIDs
        let element = result.remove(at: from)
        result.insert(element, at: clamped)
        return result
    }

    init(bookmarkStore: BookmarkStore, isScrollEnabled: Bool = true) {
        self.bookmarkStore = bookmarkStore
        self.isCollectionScrollEnabled = isScrollEnabled
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumInteritemSpacing = 16
        layout.minimumLineSpacing = 16
        layout.sectionInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        layout.itemSize = CGSize(width: FavoriteTileCell.tileLength, height: FavoriteTileCell.cellHeight)
        self.flowLayout = layout
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        setup()
        reload()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func openFolder(_ folder: BookmarkFolder) {
        folderStack.append(folder)
        currentFolder = folder
        reload()
        onNavigationChange?()
    }

    func popFolder() {
        guard !folderStack.isEmpty else { return }
        folderStack.removeLast()
        currentFolder = folderStack.last
        reload()
        onNavigationChange?()
    }

    func resetToRoot() {
        guard !isAtRoot || currentFolder != nil else { return }
        folderStack.removeAll()
        currentFolder = nil
        reload()
        onNavigationChange?()
    }

    func reload() {
        if let currentFolder {
            let bookmarks = bookmarkStore.fetchBookmarks(folderId: currentFolder.id)
            let folders = bookmarkStore.fetchFolders(parentId: currentFolder.id)
            let combined = folders.map(FavoriteItem.folder) + bookmarks.map(FavoriteItem.bookmark)
            items = StartPageViewModel.sortedFavoriteItems(combined)
        } else {
            let bookmarks = bookmarkStore.fetchFavorites(rootOnly: true)
            let folders = bookmarkStore.fetchFolders(parentId: nil, isFavorite: true)
            let combined = folders.map(FavoriteItem.folder) + bookmarks.map(FavoriteItem.bookmark)
            items = StartPageViewModel.sortedFavoriteItems(combined)
        }
        collectionView.isHidden = items.isEmpty
        emptyLabel.isHidden = !items.isEmpty
        collectionView.reloadData()
    }

    func applyOrderedFavorites(_ ordered: [UUID]) -> Bool {
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var rebuilt: [FavoriteItem] = []
        rebuilt.reserveCapacity(ordered.count)
        for id in ordered {
            guard let item = byID[id] else { return false }
            rebuilt.append(item)
        }
        items = rebuilt
        return true
    }

    private func loadableURLs(in folder: BookmarkFolder) -> [URL] {
        let all = bookmarkStore.fetchAllBookmarks(inFolderId: folder.id)
        return Array(all.map(\.url).filter { URLNormalizer.isLoadable($0) }.prefix(TabPool.livePageLimit))
    }

    func folderContextMenu(for folder: BookmarkFolder) -> UIMenu? {
        let urls = loadableURLs(in: folder)
        let actions = BookmarkFolderContextActions(
            onOpenInNewTab: { [weak self] url in
                self?.onOpenInNewTab?(url)
            },
            onOpenURLsInBackground: { [weak self] urls in
                self?.onOpenURLsInBackground?(urls)
            },
            onOpenURLsInTabGroup: { [weak self] urls, group in
                self?.onOpenURLsInTabGroup?(urls, group)
            },
            onOpenURLsInNewTabGroup: { [weak self] urls, name in
                self?.onOpenURLsInNewTabGroup?(urls, name)
            },
            onRequestEdit: { [weak self] folder in
                self?.onRequestEdit?(.editFolder(folder))
            },
            onDelete: { [weak self] folder in
                if let onDelete = self?.onDeleteItem {
                    onDelete(folder.id)
                } else {
                    do {
                        try self?.bookmarkStore.deleteFolder(id: folder.id)
                        self?.reload()
                    } catch {
                        Logger(subsystem: "com.volcrypt.OuterView", category: "Persistence")
                            .error("deleteFolder failed: \(error.localizedDescription, privacy: .public)")
                    }
                }
            },
            presentNewTabGroupPrompt: { [weak self] defaultTitle, onSave in
                BookmarkFolderContextMenu.presentNewTabGroupAlert(
                    from: self?.window,
                    defaultTitle: defaultTitle,
                    onSave: onSave
                )
            }
        )
        return BookmarkFolderContextMenu.build(
            for: folder,
            urls: urls,
            tabGroups: tabGroupsProvider?() ?? [],
            actions: actions
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let columns = StartPageViewModel.columnCount(for: traitCollection)
        let size = Self.itemSize(forContentWidth: bounds.width - 32, columns: columns)
        if flowLayout.itemSize != size {
            flowLayout.itemSize = size
            flowLayout.invalidateLayout()
        }
    }

    // MARK: - Private

    private func setup() {
        backgroundColor = .clear

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = "No Favorites Yet"
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        // Embedded in StartPageView's outer scroll view, the inner collection
        // must not trap vertical pans bound for Recently Visited.
        collectionView.isScrollEnabled = isCollectionScrollEnabled
        collectionView.alwaysBounceVertical = isCollectionScrollEnabled
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.dragInteractionEnabled = true
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.register(FavoriteTileCell.self, forCellWithReuseIdentifier: FavoriteTileCell.reuseIdentifier)
        addSubview(collectionView)

        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
}

// MARK: - UICollectionViewDataSource, UICollectionViewDelegate

extension FavoritesGridView: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: FavoriteTileCell.reuseIdentifier,
            for: indexPath
        ) as? FavoriteTileCell
        else {
            return UICollectionViewCell()
        }
        let item = items[indexPath.item]
        switch item {
        case let .bookmark(bookmark):
            cell.onCopyURL = {
                UIPasteboard.general.url = bookmark.url
            }
            cell.onDelete = { [weak self] in
                self?.onDeleteItem?(bookmark.id)
            }
            cell.configure(with: bookmark)
        case let .folder(folder):
            cell.onCopyURL = nil
            cell.onDelete = { [weak self] in
                self?.onDeleteItem?(folder.id)
            }
            let previews = bookmarkStore.fetchPreviewBookmarks(forFolderId: folder.id, limit: 4)
            cell.configure(with: folder, previewBookmarks: previews)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let item = items[indexPath.item]
        switch item {
        case let .bookmark(bookmark):
            onOpenBookmark?(bookmark.url)
        case let .folder(folder):
            openFolder(folder)
        }
    }

    func collectionView(
        _: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point _: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard indexPath.item < items.count else { return nil }
        let item = items[indexPath.item]
        switch item {
        case let .bookmark(bookmark):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let copyAction = UIAction(title: "Copy Link", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.url = bookmark.url
                }
                let deleteAction = UIAction(
                    title: "Remove from Favorites",
                    image: UIImage(systemName: "star.slash"),
                    attributes: .destructive
                ) { _ in
                    self?.onDeleteItem?(bookmark.id)
                }
                return UIMenu(children: [copyAction, deleteAction])
            }
        case let .folder(folder):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.folderContextMenu(for: folder)
            }
        }
    }
}

// MARK: - UICollectionViewDragDelegate, UICollectionViewDropDelegate

extension FavoritesGridView: UICollectionViewDragDelegate, UICollectionViewDropDelegate {
    func collectionView(
        _: UICollectionView,
        itemsForBeginning _: UIDragSession,
        at indexPath: IndexPath
    ) -> [UIDragItem] {
        guard Self.canBeginDrag(itemCount: items.count, index: indexPath.item) else { return [] }
        let dragItem = UIDragItem(itemProvider: NSItemProvider())
        dragItem.localObject = items[indexPath.item].id
        return [dragItem]
    }

    func collectionView(
        _: UICollectionView,
        dropSessionDidUpdate session: UIDropSession,
        withDestinationIndexPath _: IndexPath?
    ) -> UICollectionViewDropProposal {
        guard session.localDragSession != nil else {
            return UICollectionViewDropProposal(operation: .forbidden)
        }
        return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        performDropWith coordinator: UICollectionViewDropCoordinator
    ) {
        guard coordinator.proposal.operation == .move else { return }
        let localItems = coordinator.items.filter { $0.dragItem.localObject is UUID }
        guard !localItems.isEmpty else { return }
        let currentIDs = items.map(\.id)
        guard !currentIDs.isEmpty else { return }
        let draggedIDs = localItems.compactMap { $0.dragItem.localObject as? UUID }
        guard !draggedIDs.isEmpty else { return }
        // Nil destination means past the trailing edge.
        let rawDestination = coordinator.destinationIndexPath?.item ?? currentIDs.count
        let ordered = Self.reorderedIDs(
            currentIDs: currentIDs,
            draggedIDs: draggedIDs,
            destinationIndex: rawDestination
        )
        guard ordered != currentIDs, localItems.count == 1, let item = localItems.first else {
            for item in localItems {
                if let source = item.sourceIndexPath {
                    coordinator.drop(item.dragItem, toItemAt: source)
                }
            }
            return
        }
        guard let sourceIndexPath = item.sourceIndexPath else {
            reload()
            return
        }
        let targetItem = min(max(rawDestination, 0), ordered.count - 1)
        let targetIndexPath = IndexPath(item: targetItem, section: 0)
        collectionView.performBatchUpdates({
            _ = applyOrderedFavorites(ordered)
            collectionView.deleteItems(at: [sourceIndexPath])
            collectionView.insertItems(at: [targetIndexPath])
        }, completion: { [weak self] _ in
            guard let self else { return }
            do {
                try self.bookmarkStore.reorderItems(ordered)
            } catch {
                Logger(subsystem: "com.volcrypt.OuterView", category: "Persistence")
                    .error("reorderItems failed: \(error.localizedDescription, privacy: .public)")
                self.reload()
            }
        })
        coordinator.drop(item.dragItem, toItemAt: targetIndexPath)
    }
}
