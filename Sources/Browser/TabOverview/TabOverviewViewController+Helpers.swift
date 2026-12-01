// TabOverview — Pure filtering, scope partitioning, and tab reorder math.

import UIKit

extension TabOverviewViewController {
    nonisolated static let cellSpacing: CGFloat = 12
    nonisolated static let lineSpacing: CGFloat = 16
    nonisolated static let horizontalInset: CGFloat = 16
    nonisolated static let stripHeight: CGFloat = 52

    /// Grid density: two columns minimum, one more per 180 pt of width (260 pt on regular).
    nonisolated static func columnCount(forWidth width: CGFloat, isRegular: Bool = false) -> Int {
        if isRegular {
            return max(2, Int(floor(width / 260)))
        }
        return max(2, Int(floor(width / 180)))
    }

    /// Live filter predicate: empty query matches everything, otherwise the
    /// query must appear in the title or host, case-insensitively.
    nonisolated static func matchesFilter(title: String?, host: String?, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let needle = trimmed.lowercased()
        if let title, title.lowercased().contains(needle) {
            return true
        }
        if let host, host.lowercased().contains(needle) {
            return true
        }
        return false
    }

    nonisolated static func tabs(_ tabs: [TabOverviewItem], in mode: TabOverviewMode) -> [TabOverviewItem] {
        tabs.filter { $0.isPrivate == mode.isPrivate }
    }

    nonisolated static func tabsInScope(_ tabs: [TabOverviewItem], scope: TabScope) -> [TabOverviewItem] {
        switch scope {
        case .privateBrowsing:
            tabs.filter(\.isPrivate)
        case .standard:
            tabs.filter { !$0.isPrivate && $0.groupId == nil }
        case let .group(id):
            tabs.filter { !$0.isPrivate && $0.groupId == id }
        }
    }

    /// Standard count reflects ungrouped standard tabs (`groupId == nil`), matching Safari's `<N> Tabs`.
    nonisolated static func counts(_ tabs: [TabOverviewItem]) -> (standard: Int, privateCount: Int) {
        var standard = 0
        var privateCount = 0
        for tab in tabs {
            if tab.isPrivate {
                privateCount += 1
            } else if tab.groupId == nil {
                standard += 1
            }
        }
        return (standard, privateCount)
    }

    nonisolated static func tabsCapsuleCountTitle(count: Int) -> String {
        count == 1 ? "1 Tab" : "\(count) Tabs"
    }

    nonisolated static func otherModeTitle(for mode: TabOverviewMode) -> String {
        mode == .standard ? "Private" : "Standard"
    }

    nonisolated static func visibleTabs(
        _ tabs: [TabOverviewItem],
        mode: TabOverviewMode,
        query: String,
        groupId: UUID? = nil
    ) -> [TabOverviewItem] {
        Self.tabs(tabs, in: mode).filter {
            (mode.isPrivate || $0.groupId == groupId)
                && matchesFilter(title: $0.title, host: $0.host, query: query)
        }
    }

    static func groupCapsuleItems(
        groups: [TabGroup],
        tabs: [TabOverviewItem]
    ) -> [GroupCapsuleItem] {
        let ungroupedCount = tabs.filter { !$0.isPrivate && $0.groupId == nil }.count
        var items: [GroupCapsuleItem] = [GroupCapsuleItem(id: nil, title: "All", count: ungroupedCount)]
        var counts: [UUID: Int] = [:]
        for tab in tabs where !tab.isPrivate {
            if let groupId = tab.groupId {
                counts[groupId, default: 0] += 1
            }
        }
        for group in groups {
            let count = counts[group.id, default: 0]
            items.append(GroupCapsuleItem(id: group.id, title: group.name, count: count))
        }
        return items
    }

    /// Nil `groupId` selects ungrouped standard tabs; a UUID selects members of that group.
    nonisolated static func members(tabs: [TabOverviewItem], of groupId: UUID?) -> [TabOverviewItem] {
        guard let groupId else { return tabs.filter { !$0.isPrivate && $0.groupId == nil } }
        return tabs.filter { !$0.isPrivate && $0.groupId == groupId }
    }

    /// Selection bookkeeping after a close: a non-selected close keeps the
    /// selection; closing the selection falls back to the newest remaining
    /// tab in the same scope, or nil when nothing remains.
    nonisolated static func selectionAfterClosing(
        closedID: UUID,
        remainingTabs: [TabOverviewItem],
        selectedID: UUID?
    ) -> UUID? {
        guard selectedID == closedID else { return selectedID }
        return remainingTabs.last?.id
    }

    nonisolated static func fallbackTab(mode: TabOverviewMode) -> TabOverviewItem {
        TabOverviewItem(title: nil, host: nil, url: nil, isPrivate: mode.isPrivate)
    }

    nonisolated static func fallbackTab(for scope: TabScope, groupName: String? = nil) -> TabOverviewItem {
        TabOverviewItem(
            title: nil,
            host: nil,
            url: nil,
            isPrivate: scope.isPrivate,
            groupId: scope.groupID,
            groupName: scope.groupID != nil ? groupName : nil
        )
    }

    /// Reorder math for drag and drop. `to` is clamped into bounds; an
    /// out-of-range `from` returns the input unchanged.
    nonisolated static func moveID(_ ids: [UUID], from: Int, to: Int) -> [UUID] {
        guard !ids.isEmpty, ids.indices.contains(from) else { return ids }
        let clampedTo = min(max(to, 0), ids.count - 1)
        guard from != clampedTo else { return ids }
        var result = ids
        let element = result.remove(at: from)
        result.insert(element, at: clampedTo)
        return result
    }

    /// Multi-item drop math in pre-drop coordinates; nil means trailing edge.
    /// Dragged IDs keep drop order as one block; unknown/duplicates ignored.
    /// Single dragged tab reuses `moveID` to stay on production path.
    nonisolated static func reorderedIDs(
        currentIDs: [UUID],
        draggedIDs: [UUID],
        destinationIndex: Int
    ) -> [UUID] {
        guard !currentIDs.isEmpty, !draggedIDs.isEmpty else { return currentIDs }
        var orderedDragged: [UUID] = []
        orderedDragged.reserveCapacity(draggedIDs.count)
        var seen = Set<UUID>()
        let currentSet = Set(currentIDs)
        for id in draggedIDs {
            guard currentSet.contains(id), !seen.contains(id) else { continue }
            seen.insert(id)
            orderedDragged.append(id)
        }
        guard !orderedDragged.isEmpty else { return currentIDs }
        if orderedDragged.count == 1, let only = orderedDragged.first,
           let from = currentIDs.firstIndex(of: only)
        {
            let clampedDestination = min(max(destinationIndex, 0), currentIDs.count - 1)
            return moveID(currentIDs, from: from, to: clampedDestination)
        }
        let clamped = min(max(destinationIndex, 0), currentIDs.count)
        var draggedBefore = 0
        for (index, id) in currentIDs.enumerated() {
            if index >= clamped {
                break
            }

            if seen.contains(id) {
                draggedBefore += 1
            }
        }
        let remaining = currentIDs.filter { !seen.contains($0) }
        let insertion = min(max(clamped - draggedBefore, 0), remaining.count)
        var result = remaining
        result.insert(contentsOf: orderedDragged, at: insertion)
        return result
    }

    /// Mode-first splice: grid-ordered mode tabs first, then untouched strip order.
    /// Pure so mixed-mode splicing tests without persistence or pool.
    /// Grid IDs missing from the strip are dropped.
    nonisolated static func spliceTabOrder(
        currentIDs: [UUID],
        privacyByID: [UUID: Bool],
        orderedIDs: [UUID],
        isPrivate: Bool
    ) -> [UUID] {
        let currentSet = Set(currentIDs)
        var reordered: [UUID] = []
        reordered.reserveCapacity(orderedIDs.count)
        var reorderedSet = Set<UUID>()
        for id in orderedIDs {
            guard currentSet.contains(id), privacyByID[id] == isPrivate,
                  !reorderedSet.contains(id)
            else { continue }
            reorderedSet.insert(id)
            reordered.append(id)
        }
        var untouched: [UUID] = []
        untouched.reserveCapacity(currentIDs.count)
        for id in currentIDs where !reorderedSet.contains(id) {
            untouched.append(id)
        }
        return reordered + untouched
    }

    /// Item-level mode-first splice sharing `spliceTabOrder` so the grid
    /// model and the persisted strip resolve to the same order.
    nonisolated static func spliceTabItems(
        current: [TabOverviewItem],
        orderedIDs: [UUID],
        isPrivate: Bool
    ) -> [TabOverviewItem] {
        var privacyByID: [UUID: Bool] = [:]
        privacyByID.reserveCapacity(current.count)
        var byID: [UUID: TabOverviewItem] = [:]
        byID.reserveCapacity(current.count)
        for item in current {
            privacyByID[item.id] = item.isPrivate
            byID[item.id] = item
        }
        let splicedIDs = spliceTabOrder(
            currentIDs: current.map(\.id),
            privacyByID: privacyByID,
            orderedIDs: orderedIDs,
            isPrivate: isPrivate
        )
        return splicedIDs.compactMap { byID[$0] }
    }

    /// Scope-first splice: places reordered `scope` tabs first, followed by
    /// all other scopes' tabs in their untouched relative order.
    nonisolated static func spliceScopedTabOrder(
        currentIDs: [UUID],
        scopeByID: [UUID: TabScope],
        orderedIDs: [UUID],
        scope: TabScope
    ) -> [UUID] {
        let currentSet = Set(currentIDs)
        let scopeMembers = currentIDs.filter { scopeByID[$0] == scope }
        guard !scopeMembers.isEmpty else { return currentIDs }
        let scopeMemberSet = Set(scopeMembers)
        var reorderedScope: [UUID] = []
        reorderedScope.reserveCapacity(scopeMembers.count)
        var seen = Set<UUID>()
        for id in orderedIDs {
            guard currentSet.contains(id), scopeMemberSet.contains(id), !seen.contains(id) else {
                continue
            }
            seen.insert(id)
            reorderedScope.append(id)
        }
        for id in scopeMembers where !seen.contains(id) {
            reorderedScope.append(id)
        }
        let untouched = currentIDs.filter { !scopeMemberSet.contains($0) }
        return reorderedScope + untouched
    }

    nonisolated static func spliceScopedTabItems(
        current: [TabOverviewItem],
        orderedIDs: [UUID],
        scope: TabScope
    ) -> [TabOverviewItem] {
        var scopeByID: [UUID: TabScope] = [:]
        scopeByID.reserveCapacity(current.count)
        var byID: [UUID: TabOverviewItem] = [:]
        byID.reserveCapacity(current.count)
        for item in current {
            scopeByID[item.id] = TabScope(isPrivate: item.isPrivate, groupID: item.groupId)
            byID[item.id] = item
        }
        let splicedIDs = spliceScopedTabOrder(
            currentIDs: current.map(\.id),
            scopeByID: scopeByID,
            orderedIDs: orderedIDs,
            scope: scope
        )
        return splicedIDs.compactMap { byID[$0] }
    }
}
