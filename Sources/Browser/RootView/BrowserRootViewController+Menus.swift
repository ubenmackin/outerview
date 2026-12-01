// RootView — Back history and tab group menus for chrome buttons.

import Photos
import UIKit
import WebKit

private enum PhotoSaveFailure: Error {
    case accessDenied
}

extension BrowserRootViewController {
    // MARK: - Back History Menu

    func makeBackMenu() -> UIMenu? {
        guard let backList = peekActivePage()?.backList, !backList.isEmpty else {
            return nil
        }
        let actions = backList.reversed().map { item -> UIAction in
            let title: String = if let trimmedTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedTitle.isEmpty {
                trimmedTitle
            } else if let host = item.url.host, !host.isEmpty {
                host
            } else {
                item.url.absoluteString
            }

            var subtitle: String?
            if let host = item.url.host, !host.isEmpty {
                let path = item.url.path
                subtitle = (path.isEmpty || path == "/") ? host : (host + path)
            } else {
                subtitle = item.url.absoluteString
            }
            // Skip a subtitle repeating the title when the title fell back to the host.
            if subtitle == title {
                subtitle = nil
            }

            return UIAction(title: title, subtitle: subtitle) { [weak self] _ in
                self?.activePage()?.navigate(to: item)
            }
        }
        return UIMenu(title: "", children: actions)
    }

    // MARK: - Bookmarks Button Long-Press Menu

    func makeBookmarksButtonMenu() -> UIMenu {
        let snapshot = activePage()?.snapshot
        let hasPage = snapshot?.url.map(URLNormalizer.isLoadable) ?? false
        let isForcedStart = selectedTabID.map { forcedStartPageTabs.contains($0) } ?? false
        // Private scope never persists, so every save row disables even when a
        // loadable page is frontmost and the scope is not the selected tab's.
        let canBookmarkActive = hasPage && !isForcedStart && !isPrivateScopeActive(page: activePage())

        let readingListAction = UIAction(
            title: "Add to Reading List",
            image: UIImage(systemName: "eyeglasses"),
            attributes: canBookmarkActive ? [] : [.disabled]
        ) { [weak self] _ in
            self?.addActivePageToReadingList()
        }

        let addBookmarkAction = UIAction(
            title: "Add Bookmark",
            image: UIImage(systemName: "book"),
            attributes: canBookmarkActive ? [] : [.disabled]
        ) { [weak self] _ in
            self?.presentAddBookmarkSheet()
        }

        let isFavorite = snapshot?.url.map { bookmarkStore?.isFavorite(url: $0) ?? false } ?? false
        let favoriteAction = if isFavorite {
            UIAction(
                title: "Remove from Favorites",
                image: UIImage(systemName: "star.slash"),
                attributes: canBookmarkActive ? [] : [.disabled]
            ) { [weak self] _ in
                self?.removeActivePageFromFavorites()
            }
        } else {
            UIAction(
                title: "Add to Favorites",
                image: UIImage(systemName: "star"),
                attributes: canBookmarkActive ? [] : [.disabled]
            ) { [weak self] _ in
                self?.addActivePageToFavorites()
            }
        }

        var actions: [UIMenuElement] = [readingListAction, addBookmarkAction, favoriteAction]

        let isPrivate = overviewMode.isPrivate
        let activeGroupID = overviewController.selectedGroupID
        let scopeTabs = tabs.filter {
            $0.isPrivate == isPrivate && (isPrivate || $0.groupId == activeGroupID)
        }
        let loadableTabs: [(title: String, url: URL)] = scopeTabs.compactMap { record in
            // Private tab URLs never leave the session, so the bulk save row
            // cannot even collect them from the scoped tab list.
            guard !record.isPrivate, let url = record.url, URLNormalizer.isLoadable(url) else { return nil }
            let title = HostFormatter.displayTitle(url: url, title: record.title)
            return (title, url)
        }

        if loadableTabs.count >= 2 {
            let addMultipleAction = UIAction(
                title: "Add Bookmarks for \(loadableTabs.count) Tabs",
                image: UIImage(systemName: "book")
            ) { [weak self] _ in
                self?.presentAddBookmarksForTabsSheet(tabs: loadableTabs)
            }
            actions.append(addMultipleAction)
        }

        return UIMenu(title: "", children: actions)
    }

    func presentAddBookmarksForTabsSheet(tabs: [(title: String, url: URL)]) {
        // Bulk saves write every URL into the bookmark store, so a private
        // scope fails closed even for a direct caller.
        guard !isPrivateScopeActive(page: activePage()) else { return }
        let target = BookmarkEditorTarget.addFolderForTabs(defaultTitle: "Saved Tabs", tabs: tabs)
        presentBookmarkEditor(for: target)
    }

    // MARK: - Tab Group Menu

    func makeTabGroupMenu() -> UIMenu {
        let groups = overviewGroups()
        let isPrivate = overviewMode.isPrivate
        let activeGroupID = overviewController.selectedGroupID

        let groupActions = groups.map { group -> UIAction in
            let memberCount = tabs.filter { !$0.isPrivate && $0.groupId == group.id }.count
            return UIAction(
                title: group.name,
                subtitle: TabOverviewViewController.tabsCapsuleCountTitle(count: memberCount),
                image: UIImage(systemName: "folder"),
                state: (!isPrivate && activeGroupID == group.id) ? .on : .off
            ) { [weak self] _ in
                self?.switchToGroup(group.id)
            }
        }

        let ungroupedCount = tabs.filter { !$0.isPrivate && $0.groupId == nil }.count
        let countTitle = TabOverviewViewController.tabsCapsuleCountTitle(count: ungroupedCount)
        let privateCount = tabs.filter(\.isPrivate).count
        let privateAction = UIAction(
            title: "Private",
            subtitle: privateCount > 0 ? TabOverviewViewController.tabsCapsuleCountTitle(count: privateCount) : nil,
            image: UIImage(systemName: "hand.raised"),
            state: isPrivate ? .on : .off
        ) { [weak self] _ in
            self?.switchToPrivateMode()
        }
        let tabsAction = UIAction(
            title: countTitle,
            image: UIImage(systemName: "square.on.square"),
            state: (!isPrivate && activeGroupID == nil) ? .on : .off
        ) { [weak self] _ in
            self?.switchToStandardMode()
        }
        let newEmptyGroupAction = UIAction(
            title: "New Empty Tab Group…",
            image: UIImage(systemName: "folder.badge.plus")
        ) { [weak self] _ in
            self?.promptNewEmptyTabGroupFromBrowsing()
        }
        let modesMenu = UIMenu(options: .displayInline, children: [privateAction, tabsAction, newEmptyGroupAction])

        let closeAction = UIAction(
            title: "Close This Tab",
            image: UIImage(systemName: "xmark"),
            attributes: .destructive
        ) { [weak self] _ in
            self?.closeCurrentTab()
        }
        let moveMenu = makeMoveToGroupSubmenu(groups: groups)
        let newPrivateAction = UIAction(
            title: "New Private Tab",
            image: UIImage(systemName: "square.badge.plus")
        ) { [weak self] _ in
            self?.requestNewPrivateTab()
        }
        let newTabAction = UIAction(
            title: "New Tab",
            image: UIImage(systemName: "plus.square.on.square")
        ) { [weak self] _ in
            guard let self else { return }
            if self.overviewMode.isPrivate {
                self.syncOverviewScope(to: .standard)
                self.createNewTab(isPrivate: false, inheritsActiveGroup: false)
            } else {
                self.createNewTab(isPrivate: false, groupId: self.overviewController.selectedGroupID)
            }
        }
        let recentlyClosedMenu = makeRecentlyClosedMenu()
        let opsMenu = UIMenu(options: .displayInline, children: [closeAction, moveMenu, recentlyClosedMenu, newPrivateAction, newTabAction])

        var topChildren: [UIMenuElement] = []
        if !groupActions.isEmpty {
            let groupsSection = UIMenu(options: .displayInline, children: groupActions)
            topChildren.append(groupsSection)
        }
        topChildren.append(modesMenu)
        topChildren.append(opsMenu)

        return UIMenu(title: "", children: topChildren)
    }

    private func makeMoveToGroupSubmenu(groups: [TabGroup]) -> UIMenu {
        guard let selectedTabID else {
            return UIMenu(
                title: "Move to Tab Group",
                image: UIImage(systemName: "arrow.up.right.square"),
                children: []
            )
        }
        return makeMoveToGroupMenu(forTabID: selectedTabID, groups: groups)
            ?? UIMenu(
                title: "Move to Tab Group",
                image: UIImage(systemName: "arrow.up.right.square"),
                children: []
            )
    }

    func makeMoveToGroupMenu(forTabID tabID: UUID, groups: [TabGroup]? = nil) -> UIMenu? {
        guard let targetTab = tabs.first(where: { $0.id == tabID }), !targetTab.isPrivate else {
            return nil
        }
        let resolvedGroups = groups ?? overviewGroups()
        var actions: [UIMenuElement] = []
        let newGroupAction = UIAction(
            title: "New Tab Group…",
            image: UIImage(systemName: "plus")
        ) { [weak self] _ in
            self?.promptNewTabGroup(movingTabID: tabID)
        }
        actions.append(newGroupAction)

        if targetTab.groupId != nil {
            let standardCount = tabs.filter { !$0.isPrivate && $0.groupId == nil }.count
            let ungroupTitle = TabOverviewViewController.tabsCapsuleCountTitle(count: standardCount)
            let ungroupAction = UIAction(
                title: ungroupTitle,
                image: UIImage(systemName: "square.on.square"),
                state: .off
            ) { [weak self] _ in
                self?.assignTabFromBrowsing(id: tabID, to: nil, switchIntoDestination: false)
            }
            actions.append(ungroupAction)
        }

        for group in resolvedGroups {
            let action = UIAction(
                title: group.name,
                image: UIImage(systemName: "folder"),
                state: (targetTab.groupId == group.id) ? .on : .off
            ) { [weak self] _ in
                self?.assignTabFromBrowsing(id: tabID, to: group.id, switchIntoDestination: false)
            }
            actions.append(action)
        }

        return UIMenu(
            title: "Move to Tab Group",
            image: UIImage(systemName: "arrow.up.right.square"),
            children: actions
        )
    }

    func currentTabCount() -> Int {
        let isPrivate = overviewMode.isPrivate
        let activeGroupID = overviewController.selectedGroupID
        return tabs.filter {
            $0.isPrivate == isPrivate && (isPrivate || $0.groupId == activeGroupID)
        }.count
    }

    func switchToGroup(_ id: UUID) {
        let groups = overviewGroups()
        guard groups.contains(where: { $0.id == id }) else { return }
        syncOverviewScope(to: .group(id), groups: groups, animated: true)
        if let existingID = preferredTabID(in: .group(id), groups: groups) {
            selectTab(id: existingID)
        } else {
            createNewTab(isPrivate: false, groupId: id)
        }
        applyBrowsingResumed(animated: true)
        updateTabStrip()
        updateRailItems()
    }

    func makeRecentlyClosedMenu() -> UIMenu {
        let children: [UIMenuElement] = if recentlyClosedTabs.isEmpty {
            [UIAction(title: "No Recently Closed Tabs", attributes: .disabled) { _ in }]
        } else {
            recentlyClosedTabs.prefix(10).map { tab -> UIAction in
                let trimmed = tab.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = !trimmed.isEmpty ? trimmed : (tab.url?.host ?? "Untitled")
                return UIAction(
                    title: title,
                    image: UIImage(systemName: "globe")
                ) { [weak self] _ in
                    self?.restoreRecentlyClosedTab(tab)
                }
            }
        }
        return UIMenu(
            title: "Recently Closed Tabs",
            image: UIImage(systemName: "clock.arrow.circlepath"),
            children: children
        )
    }

    func restoreRecentlyClosedTab(_ record: TabRecord) {
        recentlyClosedTabs.removeAll { $0.id == record.id }
        let groups = overviewGroups()
        let validGroupID = record.groupId.flatMap { gid in
            groups.contains(where: { $0.id == gid }) ? gid : nil
        }
        let targetScope = TabScope(isPrivate: false, groupID: validGroupID)
        syncOverviewScope(to: targetScope, groups: groups, animated: true)
        let fresh = TabRecord(
            url: record.url,
            title: record.title,
            isPrivate: false,
            groupId: validGroupID
        )
        tabs.append(fresh)
        tabPool.create(fresh)
        do {
            try tabStore?.saveSession(tabs: tabs, selected: fresh.id)
        } catch {
            logPersistenceError(error, operation: "saveSession")
        }
        selectTab(id: fresh.id)
        applyBrowsingResumed(animated: true)
        updateTabStrip()
        updateRailItems()
    }

    func switchToPrivateMode() {
        requestPrivateMode { [weak self] in self?.performSwitchToPrivateMode() }
    }

    /// Authenticated creation of a private tab: the shield is re-asserted here
    /// because `createNewTab` selects the private tab without touching it, so a
    /// locked or backgrounded session would otherwise show content unshielded.
    func requestNewPrivateTab() {
        requestPrivateMode { [weak self] in
            guard let self else { return }
            self.syncOverviewScope(to: .privateBrowsing)
            self.createNewTab(isPrivate: true)
            self.updatePrivacyShieldVisibility()
        }
    }

    func performSwitchToPrivateMode() {
        syncOverviewScope(to: .privateBrowsing, animated: true)
        if let existingID = preferredTabID(in: .privateBrowsing) {
            selectTab(id: existingID)
        } else {
            createNewTab(isPrivate: true)
        }
        applyBrowsingResumed(animated: true)
        updateTabStrip()
        updateRailItems()
    }

    func switchToStandardMode() {
        syncOverviewScope(to: .standard, animated: true)
        if let existingID = preferredTabID(in: .standard) {
            selectTab(id: existingID)
        } else {
            createNewTab(isPrivate: false, inheritsActiveGroup: false)
        }
        applyBrowsingResumed(animated: true)
        updateTabStrip()
        updateRailItems()
    }

    func closeCurrentTab() {
        guard let id = selectedTabID else { return }
        closeTab(id: id, replacementIfEmpty: nil)
    }

    func assignCurrentTab(to groupID: UUID?) {
        guard let id = selectedTabID else { return }
        assignTabFromBrowsing(id: id, to: groupID, switchIntoDestination: false)
    }

    func assignTabFromBrowsing(id: UUID, to groupID: UUID?, switchIntoDestination: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == id }),
              !tabs[index].isPrivate
        else { return }
        let originScope = activeScope
        let destinationScope = TabScope(isPrivate: false, groupID: groupID)
        guard TabScope(isPrivate: false, groupID: tabs[index].groupId) != destinationScope else { return }

        tabs[index].groupId = groupID
        do {
            try tabStore?.saveSession(tabs: tabs, selected: selectedTabID)
            try tabStore?.assignTab(id: id, toGroup: groupID)
        } catch {
            logPersistenceError(error, operation: "assignTab")
        }

        let groups = overviewGroups()
        if switchIntoDestination {
            syncOverviewScope(to: destinationScope, groups: groups, animated: true)
            selectTab(id: id)
        } else if selectedTabID == id, originScope != destinationScope {
            if let nextInOrigin = preferredTabID(in: originScope, groups: groups) {
                selectTab(id: nextInOrigin)
            } else {
                let replacement = TabRecord(isPrivate: false, groupId: originScope.groupID)
                tabs.append(replacement)
                tabPool.create(replacement)
                if replacement.groupId == nil {
                    lastSelectedUngroupedTabID = replacement.id
                }
                do {
                    try tabStore?.saveSession(tabs: tabs, selected: replacement.id)
                } catch {
                    logPersistenceError(error, operation: "saveSession")
                }
                selectTab(id: replacement.id)
            }
            refreshOverview(groups: groups, selectedGroupID: originScope.groupID, animated: true)
        } else {
            refreshOverview(groups: groups, selectedGroupID: originScope.groupID, animated: true)
        }
        updateTabStrip()
        updateRailItems()
    }

    func promptNewTabGroupWithCurrentTab() {
        guard let id = selectedTabID else { return }
        promptNewTabGroup(movingTabID: id)
    }

    func promptNewTabGroup(movingTabID tabID: UUID) {
        let alert = UIAlertController(
            title: "New Tab Group",
            message: "Enter a name for this tab group.",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "Tab Group Name"
            field.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Create", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty
            else { return }
            do {
                if let group = try self.tabStore?.createGroup(name: name) {
                    self.assignTabFromBrowsing(id: tabID, to: group.id, switchIntoDestination: true)
                }
            } catch {
                self.logPersistenceError(error, operation: "createGroup")
            }
        })
        present(alert, animated: true)
    }

    func promptNewEmptyTabGroupFromBrowsing() {
        let alert = UIAlertController(
            title: "New Tab Group",
            message: "Enter a name for this tab group.",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "Tab Group Name"
            field.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Create", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty
            else { return }
            do {
                if let group = try self.tabStore?.createGroup(name: name) {
                    let groups = self.overviewGroups()
                    self.syncOverviewScope(to: .group(group.id), groups: groups, animated: true)
                    self.createNewTab(isPrivate: false, groupId: group.id)
                    self.updateTabStrip()
                    self.updateRailItems()
                }
            } catch {
                self.logPersistenceError(error, operation: "createGroup")
            }
        })
        present(alert, animated: true)
    }

    func promptOpenURLInNewGroup(_ url: URL, suggestedName: String) {
        let host = HostFormatter.host(of: url)
        let rootHost = host.split(separator: ".").first.map(String.init) ?? host
        let defaultName = host.isEmpty ? "" : String(rootHost.capitalized.prefix(TabGroup.maxNameLength))
        guard view.window != nil, presentedViewController == nil else {
            let fallback = defaultName.isEmpty ? suggestedName : defaultName
            openURLsInNewGroup([url], name: fallback)
            return
        }
        let alert = UIAlertController(
            title: "New Tab Group",
            message: "Enter a name for this tab group.",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "Tab Group Name"
            field.text = defaultName
            field.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Create", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let raw = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolved = raw.isEmpty ? (defaultName.isEmpty ? suggestedName : defaultName) : raw
            self.openURLsInNewGroup([url], name: resolved)
        })
        present(alert, animated: true)
    }

    // MARK: - Photos

    func saveImageToPhotos(from url: URL) {
        guard URLNormalizer.isLoadable(url) else { return }
        let page = peekActivePage()
        let isPrivate = page?.isPrivateTab ?? resolvedScopeIsPrivate()
        Task { [weak self, weak page] in
            guard let self else { return }
            do {
                let data = try await self.fetchImageData(from: url, isPrivate: isPrivate, privatePage: page)
                try await self.saveImageDataToPhotos(data)
            } catch {
                self.processPhotoSaveFailure(error)
            }
        }
    }

    /// Routes private image fetches through an isolated ephemeral session seeded with the page's
    /// non-persistent cookies so Private Browsing never leaks requests or cookies into `URLSession.shared`.
    private func fetchImageData(
        from url: URL,
        isPrivate: Bool,
        privatePage: WebPageController?
    ) async throws -> Data {
        guard isPrivate else {
            let (data, _) = try await URLSession.shared.data(from: url)
            return data
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        let cookieStorage = HTTPCookieStorage()
        if let privatePage {
            let cookies = await privatePage.webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            for cookie in cookies {
                cookieStorage.setCookie(cookie)
            }
        }
        configuration.httpCookieStorage = cookieStorage
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, _) = try await session.data(from: url)
        return data
    }

    private func saveImageDataToPhotos(_ data: Data) async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch status {
        case .notDetermined:
            let granted = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard granted == .authorized || granted == .limited else {
                throw PhotoSaveFailure.accessDenied
            }
        case .limited, .authorized:
            break
        default:
            throw PhotoSaveFailure.accessDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
        }
    }

    private func processPhotoSaveFailure(_ error: Error) {
        guard error is PhotoSaveFailure else {
            logPersistenceError(error, operation: "saveImageToPhotos")
            return
        }
        let alert = UIAlertController(
            title: "Can't Save Photo",
            message: "OuterView does not have permission to add to your photo library.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    // MARK: - Element Context

    /// The only place action closures are constructed: each maps a URL back
    /// to a root-level capability, so pages never reach into stores directly.
    func makeElementContextActions() -> ElementContextActions {
        ElementContextActions(
            openLink: { [weak self] url in self?.loadActivePage(url) },
            openInNewTab: { [weak self] url in self?.openInNewTab(url: url, background: true, isPrivate: nil) },
            tabGroupsProvider: { [weak self] in self?.overviewGroups() ?? [] },
            openInTabGroup: { [weak self] url, group in self?.openURLsInGroup([url], groupId: group.id) },
            openInNewTabGroup: { [weak self] url, name in self?.promptOpenURLInNewGroup(url, suggestedName: name) },
            downloadLinkedFile: { [weak self] url in self?.downloadLinkedFile(url: url) },
            addToReadingList: { [weak self] url in self?.addReadingListEntry(url: url) },
            copyLink: { [weak self] url in self?.copyElementURLToPasteboard(url) },
            share: { [weak self] url in self?.shareElementURL(url) },
            saveToPhotos: { [weak self] url in self?.saveImageToPhotos(from: url) },
            copyImage: { [weak self] url in self?.copyElementURLToPasteboard(url) }
        )
    }

    func downloadLinkedFile(url: URL) {
        guard URLNormalizer.isLoadable(url) else { return }
        let fallback = url.lastPathComponent.isEmpty ? "download" : url.lastPathComponent
        let request = URLRequest(url: url)
        if resolvedScopeIsPrivate() {
            guard let page = activePage(), page.isPrivateTab else {
                let rowID = downloadsManager.registerRow(
                    name: DownloadsManager.sanitizedFileName(fallback),
                    fileURL: nil
                )
                downloadsManager.failDownload(id: rowID, reason: "Download unavailable")
                return
            }
            Task { @MainActor [weak self, weak page] in
                guard let self, let page else { return }
                let download = await page.webView.startDownload(using: request)
                _ = self.downloadsManager.begin(download: download, suggestedName: fallback)
            }
            return
        }
        let rowID = downloadsManager.registerRow(
            name: DownloadsManager.sanitizedFileName(fallback),
            fileURL: nil
        )
        if BackgroundDownloadService.shared.start(request: request, suggestedName: fallback, reusing: rowID) == nil {
            downloadsManager.failDownload(id: rowID, reason: "Download service unavailable")
        }
    }

    private func addReadingListEntry(url: URL) {
        guard URLNormalizer.isLoadable(url) else { return }
        // A link opened from a private page is private content, so it never
        // reaches the reading list even though it is not the active page's URL.
        guard !resolvedScopeIsPrivate() else { return }
        let title = HostFormatter.displayTitle(url: url, title: nil)
        do {
            try readingListStore?.add(title: title, url: url)
        } catch {
            logPersistenceError(error, operation: "addToReadingList")
        }
    }

    private func copyElementURLToPasteboard(_ url: URL) {
        UIPasteboard.general.url = url
    }

    private func shareElementURL(_ url: URL) {
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        presentPopover(activity)
    }
}
