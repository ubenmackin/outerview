// RootView — Snapshot listener wiring plus start-page and pill refresh.

import Foundation
import OSLog
import UIKit

extension BrowserRootViewController {
    // MARK: - Snapshots

    /// Single owner for page wiring: menus, zoom, downloads plus privacy routing.
    /// Called at checkout before load so standard tabs never take private path.
    func wirePage(_ page: WebPageController, for id: UUID) {
        page.contextActions = elementContextActions
        page.siteZoomStore = siteZoomStore
        page.websiteSettingsStore = websiteSettingsStore
        page.downloadsManager = downloadsManager
        page.isPrivateTab = tabs.first(where: { $0.id == id })?.isPrivate ?? true
        page.backgroundService = BackgroundDownloadService.shared
        page.uiDelegateHandler = self
    }

    func ensureSnapshotListener(for id: UUID, page: WebPageController) {
        // Recreated pages arrive unwired; reassert routing before listening.
        wirePage(page, for: id)
        if let bound = boundListenerPages[id],
           bound == ObjectIdentifier(page),
           snapshotListenerIDs[id] != nil
        {
            return
        }
        let listenerID = page.addSnapshotListener { [weak self] snapshot in
            guard let self else { return }
            self.handleSnapshot(snapshot, for: id)
        }
        snapshotListenerIDs[id] = listenerID
        boundListenerPages[id] = ObjectIdentifier(page)
    }

    func handleSnapshot(_ snapshot: WebPageSnapshot, for id: UUID) {
        var didChange = false
        var didCommitNewURL = false
        var didTitleChange = false
        // Fail-closed: a missing tab never records history.
        var isPrivateTab = true
        // Rejected schemes never persist: neither the in-memory strip nor the
        // stores may adopt them, even if the web view somehow reports one.
        let isSnapshotURLAllowed = snapshot.url.map(URLNormalizer.isLoadable) ?? true
        if let index = tabs.firstIndex(where: { $0.id == id }) {
            let record = tabs[index]
            isPrivateTab = record.isPrivate
            if !isSnapshotURLAllowed {
                if record.url != nil || record.title != nil {
                    didChange = true
                    record.url = nil
                    record.title = nil
                    record.lastActiveAt = Date()
                    do {
                        try tabStore?.upsertTab(record)
                    } catch {
                        logPersistenceError(error, operation: "upsertTab")
                    }
                }
            } else if record.url != snapshot.url || record.title != snapshot.title {
                didChange = true
                let isNewCommittedURL = snapshot.url != nil && lastCommittedURLByTab[id] != snapshot.url
                didCommitNewURL = isNewCommittedURL
                if isNewCommittedURL, let snapURL = snapshot.url {
                    lastCommittedURLByTab[id] = snapURL
                }
                didTitleChange = record.title != snapshot.title
                record.url = snapshot.url
                record.title = snapshot.title
                record.lastActiveAt = Date()
                do {
                    try tabStore?.upsertTab(record)
                } catch {
                    logPersistenceError(error, operation: "upsertTab")
                }
            }
        }
        // One history row per committed navigation; progress and title refreshes
        // for the same URL must not duplicate it. Private tabs never record.
        if didCommitNewURL, let url = snapshot.url, URLNormalizer.isLoadable(url), snapshot.lastError == nil, !isPrivateTab {
            let title = HostFormatter.displayTitle(url: url, title: snapshot.title)
            do {
                try historyStore?.record(visit: PageVisit(url: url, title: title))
                updateStartPageContent(with: snapshot)
            } catch {
                logPersistenceError(error, operation: "recordVisit")
            }
        }
        if !didCommitNewURL, didTitleChange, !isPrivateTab, snapshot.lastError == nil, let url = snapshot.url, URLNormalizer.isLoadable(url),
           tabs.first(where: { $0.id == id })?.url == url,
           let trimmed = snapshot.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty
        {
            let title = HostFormatter.displayTitle(url: url, title: trimmed)
            do {
                try historyStore?.refreshTitle(url: url, title: title)
            } catch {
                logPersistenceError(error, operation: "refreshHistoryTitle")
            }
        }
        if didChange {
            if isOverviewVisible {
                overviewController.setItems(overviewItems(), selectedID: selectedTabID)
            }
            updateTabStrip()
        }
        if snapshot.progress == 1, snapshot.lastError == nil, URLNormalizer.isLoadable(snapshot.url) {
            capturePreview(for: id)
        }
        guard id == selectedTabID else { return }
        refreshForSnapshot(snapshot)
    }

    /// Eager capture keeps finished loads in in-memory truth so evicted
    /// tabs still resolve real pixels when the grid opens later.
    @MainActor
    func capturePreview(for id: UUID) {
        guard let page = tabPool.pages.first(where: { $0.id == id })?.page else { return }
        // Unloaded pages have no committed URL, so snapshotting would store
        // a blank rectangle that hides the synthesized fallback.
        if page.snapshot.url == nil {
            return
        }
        page.takeSnapshot { [weak self] image in
            guard let self, let image else { return }
            self.screenshotTabPreviews[id] = image
            self.overviewController.setPreview(image, for: id)
            let isPrivate = self.tabs.first(where: { $0.id == id })?.isPrivate ?? true
            if !isPrivate {
                // Disk writes stay off the critical path: the grid already updated,
                // so persistence follows without blocking the snapshot callback.
                TabPreviewStore.saveToDisk(image, for: id)
            }
            for (index, item) in self.overviewController.visibleItems.enumerated() where item.id == id {
                self.overviewController.collectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
                break
            }
        }
    }

    func refreshForActiveSnapshot() {
        guard let page = peekActivePage() else {
            startPageContainer.isHidden = false
            return
        }
        refreshForSnapshot(page.snapshot)
    }

    func refreshForSnapshot(_ snapshot: WebPageSnapshot) {
        guard let id = selectedTabID else { return }
        let showStart = shouldShowStartPage(for: id, snapshot: snapshot)
        startPageContainer.isHidden = !showStart
        if let webView = peekActivePage()?.webView {
            webView.isHidden = showStart
        }
        updateStartPageContent(with: snapshot)
        updatePillForSnapshot(snapshot)
        updateErrorOverlay(for: snapshot)
        updateRailItems()
        let isPrivate = tabs.first(where: { $0.id == id })?.isPrivate ?? true
        updateHandoffActivity(for: snapshot, isPrivate: isPrivate, showStart: showStart)
    }

    func updateHandoffActivity(for snapshot: WebPageSnapshot, isPrivate: Bool, showStart: Bool) {
        if !isPrivate, !showStart, let url = snapshot.url, URLNormalizer.isLoadable(url) {
            let activity = userActivity ?? NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
            activity.webpageURL = url
            activity.title = snapshot.title ?? url.host
            activity.isEligibleForHandoff = true
            activity.becomeCurrent()
            userActivity = activity
        } else {
            userActivity?.invalidate()
            userActivity = nil
        }
    }

    func updateStartPageContent(with snapshot: WebPageSnapshot? = nil) {
        let snapshot = snapshot ?? peekActivePage()?.snapshot
        startPageView?.updateActivePage(url: snapshot?.url, title: snapshot?.title)
        startPageView?.reload()
        bookmarksLibraryView.startPageView?.reload()
        if isEditingAddress {
            let favorites = StartPageViewModel.sortedFavorites(bookmarkStore?.fetchFavorites(rootOnly: true) ?? [])
            editorView.setFavorites(favorites)
        }
    }

    func updatePillForSnapshot(_ snapshot: WebPageSnapshot) {
        let isLoading = snapshot.url != nil && snapshot.progress < 1 && snapshot.lastError == nil
        pillView.configure(url: snapshot.url, isSecure: snapshot.isSecure, isLoading: isLoading)
        if chromePlacement == .regular, chromeController.state.pill == .minified {
            updateRegularPillGeometry()
        }
    }
}
