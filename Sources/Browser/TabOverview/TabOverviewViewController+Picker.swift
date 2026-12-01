// TabOverview — Picker bar state, group management menus, drop targets, and sheet coordination.

import UIKit

/// UserDefaults keys libraryTab as Int, overviewMode as String, and overviewGroup as String.
/// Private mode never persists; unknown group IDs restore as nil.
extension TabOverviewViewController {
    nonisolated static let overviewModeDefaultsKey = "overviewMode"
    nonisolated static let overviewGroupDefaultsKey = "overviewGroup"

    nonisolated static func storedOverviewMode(defaults: UserDefaults = .standard) -> TabOverviewMode {
        guard let raw = defaults.string(forKey: overviewModeDefaultsKey),
              raw == "standard"
        else {
            return .standard
        }
        return .standard
    }

    nonisolated static func storedOverviewGroupID(defaults: UserDefaults = .standard) -> UUID? {
        guard let raw = defaults.string(forKey: overviewGroupDefaultsKey),
              let id = UUID(uuidString: raw)
        else {
            return nil
        }
        return id
    }

    nonisolated static func persistOverviewSelection(
        mode: TabOverviewMode,
        groupID: UUID?,
        defaults: UserDefaults = .standard
    ) {
        guard !mode.isPrivate else {
            defaults.removeObject(forKey: overviewModeDefaultsKey)
            defaults.removeObject(forKey: overviewGroupDefaultsKey)
            return
        }
        defaults.set("standard", forKey: overviewModeDefaultsKey)
        if let groupID {
            defaults.set(groupID.uuidString, forKey: overviewGroupDefaultsKey)
        } else {
            defaults.removeObject(forKey: overviewGroupDefaultsKey)
        }
    }

    func updatePickerBar(animated: Bool = false) {
        let totals = Self.counts(allTabs)
        pickerBar.render(
            state: TabGroupsSheetState(
                isPrivate: mode.isPrivate,
                selectedGroupID: selectedGroupID,
                standardCount: totals.standard,
                privateCount: totals.privateCount,
                groups: Self.groupCapsuleItems(groups: allGroups, tabs: allTabs)
            ),
            animated: animated
        )
    }

    func applyPickerSelection(_ selection: PickerSelection) {
        switch selection {
        case .allStandard:
            applySelectionBatched(mode: .standard, groupID: nil, notify: true)
            Self.persistOverviewSelection(mode: .standard, groupID: nil, defaults: selectionDefaults)
        case .private:
            applySelectionBatched(mode: .privateMode, groupID: nil, notify: true)
            Self.persistOverviewSelection(mode: .privateMode, groupID: nil, defaults: selectionDefaults)
        case let .group(id):
            applySelectionBatched(mode: .standard, groupID: id, notify: true)
            Self.persistOverviewSelection(mode: .standard, groupID: id, defaults: selectionDefaults)
        }
    }

    func handleDroppedTabs(_ tabIDs: [UUID], onto targetSelection: PickerSelection) {
        let targetGroupID: UUID?
        switch targetSelection {
        case .allStandard:
            targetGroupID = nil
        case let .group(id):
            targetGroupID = id
        case .private:
            return
        }
        for id in tabIDs {
            guard let tab = allTabs.first(where: { $0.id == id }),
                  !tab.isPrivate,
                  tab.groupId != targetGroupID
            else { continue }
            delegate?.tabOverview(self, didAssignTab: id, toGroup: targetGroupID)
        }
    }

    /// Synchronous overview actions backing both the rail deferred menu and the inline bar menu.
    func overviewMenuActions(includesCloseAll: Bool) -> [UIAction] {
        var actions: [UIAction] = [
            UIAction(title: "Manage Tab Groups", image: UIImage(systemName: "list.bullet.rectangle")) { [weak self] _ in
                self?.showGroupsSheet()
            },
            UIAction(title: "New Group…", image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                self?.promptNewGroupCreation(withTabIDs: [])
            }
        ]
        if !mode.isPrivate,
           let groupID = selectedGroupID,
           let group = allGroups.first(where: { $0.id == groupID })
        {
            let groupTabs = Self.tabsInScope(allTabs, scope: .group(groupID))
            let loadableCount = groupTabs.compactMap(\.url).filter(URLNormalizer.isLoadable).count
            actions.append(
                UIAction(title: "Rename Tab Group…", image: UIImage(systemName: "pencil")) { [weak self] _ in
                    self?.promptOverviewGroupRename(id: group.id, currentName: group.name)
                }
            )
            if loadableCount > 0 {
                actions.append(
                    UIAction(title: "Copy Links", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                        self?.copyLinksInGroup(id: group.id)
                    }
                )
                actions.append(
                    UIAction(title: "Bookmark Tab Group…", image: UIImage(systemName: "book")) { [weak self] _ in
                        guard let self else { return }
                        self.delegate?.tabOverview(self, didBookmarkGroup: group.id)
                    }
                )
            }
            actions.append(
                UIAction(
                    title: "Delete Tab Group…",
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { [weak self] _ in
                    self?.confirmOverviewGroupDelete(id: group.id, name: group.name, count: groupTabs.count)
                }
            )
        }
        if includesCloseAll {
            actions.append(
                UIAction(title: "Close All Tabs", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    self?.showCloseAllSheet()
                }
            )
        }
        return actions
    }

    func makePickerGroupContextMenu(for groupID: UUID) -> UIMenu? {
        guard let group = allGroups.first(where: { $0.id == groupID }) else { return nil }
        let groupTabs = Self.tabsInScope(allTabs, scope: .group(groupID))
        let hasLinks = groupTabs.compactMap(\.url).contains(where: URLNormalizer.isLoadable)
        var items: [UIMenuElement] = [
            UIAction(title: "New Tab in “\(group.name)”", image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in
                guard let self else { return }
                self.delegate?.tabOverviewDidRequestNewTab(self, inScope: .group(groupID))
            },
            UIAction(title: "Rename Tab Group…", image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.promptOverviewGroupRename(id: group.id, currentName: group.name)
            }
        ]
        if hasLinks {
            items.append(
                UIAction(title: "Copy Links", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                    self?.copyLinksInGroup(id: group.id)
                }
            )
            items.append(
                UIAction(title: "Bookmark Tab Group…", image: UIImage(systemName: "book")) { [weak self] _ in
                    guard let self else { return }
                    self.delegate?.tabOverview(self, didBookmarkGroup: group.id)
                }
            )
        }
        items.append(
            UIAction(
                title: "Delete Tab Group…",
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { [weak self] _ in
                self?.confirmOverviewGroupDelete(id: group.id, name: group.name, count: groupTabs.count)
            }
        )
        return UIMenu(title: group.name, children: items)
    }

    /// Overview commands shared by the rail ellipsis menu.
    func makeOverviewMenu(includesCloseAll: Bool) -> UIMenu {
        UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else {
                    completion([])
                    return
                }
                completion(self.overviewMenuActions(includesCloseAll: includesCloseAll))
            }
        ])
    }

    func makeInlineOverviewMenu() -> UIMenu {
        UIMenu(children: overviewMenuActions(includesCloseAll: true))
    }

    func moveToGroupMenu(forTab id: UUID) -> UIMenu {
        let tab = allTabs.first(where: { $0.id == id })
        var children: [UIMenuElement] = [
            UIAction(title: "New Tab Group…", image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.promptNewGroupCreation(withTabIDs: [id])
            }
        ]
        if tab?.groupId != nil {
            let ungroupedCount = Self.counts(allTabs).standard
            let ungroupedTitle = Self.tabsCapsuleCountTitle(count: ungroupedCount)
            children.append(
                UIAction(
                    title: ungroupedTitle,
                    image: UIImage(systemName: "square.on.square")
                ) { [weak self] _ in
                    guard let self else { return }
                    self.delegate?.tabOverview(self, didAssignTab: id, toGroup: nil)
                }
            )
        }
        for group in allGroups {
            let action = UIAction(
                title: group.name,
                image: UIImage(systemName: "folder"),
                state: tab?.groupId == group.id ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.delegate?.tabOverview(self, didAssignTab: id, toGroup: group.id)
            }
            children.append(action)
        }
        return UIMenu(title: "Move to Tab Group", image: UIImage(systemName: "arrow.up.right.square"), children: children)
    }

    func copyLinksInGroup(id: UUID) {
        let urls = Self.tabsInScope(allTabs, scope: .group(id))
            .compactMap(\.url)
            .filter(URLNormalizer.isLoadable)
        guard !urls.isEmpty else { return }
        UIPasteboard.general.urls = urls
        UIPasteboard.general.string = urls.map(\.absoluteString).joined(separator: "\n")
    }

    func promptNewGroupCreation(withTabIDs tabIDs: [UUID]) {
        guard presentedViewController == nil else { return }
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
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let raw = alert?.textFields?.first?.text,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            self.delegate?.tabOverview(self, didCreateGroup: name, withTabIDs: tabIDs)
        })
        if let popover = alert.popoverPresentationController {
            popover.sourceView = pickerBar
            popover.sourceRect = pickerBar.bounds
        }
        present(alert, animated: true)
    }

    private func promptOverviewGroupRename(id: UUID, currentName: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Rename Tab Group", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = currentName
            field.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let raw = alert?.textFields?.first?.text,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return }
            let updated = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            self.delegate?.tabOverview(self, didRenameGroup: id, toName: updated)
        })
        present(alert, animated: true)
    }

    private func confirmOverviewGroupDelete(id: UUID, name: String, count: Int) {
        guard presentedViewController == nil else { return }
        let countLabel = Self.tabsCapsuleCountTitle(count: count).lowercased()
        let message = count > 0
            ? "Deleting “\(name)” will also close its \(countLabel)."
            : "Are you sure you want to delete “\(name)”?"
        let alert = UIAlertController(
            title: "Delete “\(name)”?",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.delegate?.tabOverview(self, didDeleteGroup: id)
        })
        present(alert, animated: true)
    }

    func showGroupsSheet() {
        guard presentedViewController == nil else { return }
        let sheet = TabGroupsSheetController(stateProvider: { [weak self] in
            guard let self else {
                return TabGroupsSheetState(
                    isPrivate: false,
                    selectedGroupID: nil,
                    standardCount: 0,
                    privateCount: 0,
                    groups: []
                )
            }
            let totals = Self.counts(allTabs)
            return TabGroupsSheetState(
                isPrivate: mode.isPrivate,
                selectedGroupID: selectedGroupID,
                standardCount: totals.standard,
                privateCount: totals.privateCount,
                groups: Self.groupCapsuleItems(groups: allGroups, tabs: allTabs)
            )
        })
        sheet.onAction = { [weak self] in self?.handleGroupsSheetAction($0) }
        sheet.modalPresentationStyle = .pageSheet
        if let presentation = sheet.sheetPresentationController {
            presentation.detents = [.medium(), .large()]
            presentation.prefersGrabberVisible = true
        }
        present(sheet, animated: true)
    }

    func handleGroupsSheetAction(_ action: TabGroupsSheetController.Action) {
        switch action {
        case .selectStandardAll:
            applySelectionBatched(mode: .standard, groupID: nil, notify: true)
            Self.persistOverviewSelection(mode: .standard, groupID: nil, defaults: selectionDefaults)
        case .selectPrivate:
            applySelectionBatched(mode: .privateMode, groupID: nil, notify: true)
            Self.persistOverviewSelection(mode: .privateMode, groupID: nil, defaults: selectionDefaults)
        case let .selectGroup(id):
            applySelectionBatched(mode: .standard, groupID: id, notify: true)
            Self.persistOverviewSelection(mode: .standard, groupID: id, defaults: selectionDefaults)
        case let .createGroup(name, withAllStandardTabs):
            let tabIDs = withAllStandardTabs ? Self.tabsInScope(allTabs, scope: .standard).map(\.id) : []
            delegate?.tabOverview(self, didCreateGroup: name, withTabIDs: tabIDs)
        case let .renameGroup(id, name):
            delegate?.tabOverview(self, didRenameGroup: id, toName: name)
        case let .deleteGroup(id):
            delegate?.tabOverview(self, didDeleteGroup: id)
        case let .reorderGroups(orderedIDs):
            delegate?.tabOverview(self, didReorderGroups: orderedIDs)
        case let .copyGroupLinks(id):
            copyLinksInGroup(id: id)
        case let .bookmarkGroup(id):
            delegate?.tabOverview(self, didBookmarkGroup: id)
        }
    }
}
