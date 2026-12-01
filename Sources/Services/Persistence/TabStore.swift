// Persistence — Tab strip plus group store; private tabs never persist.

import Foundation
import os
import SwiftData

enum TabStoreError: Error, LocalizedError, Equatable {
    case invalidGroupName
    case groupNotFound
    case tabNotFound

    var errorDescription: String? {
        switch self {
        case .invalidGroupName:
            "Group names must not be empty."
        case .groupNotFound:
            "The requested tab group could not be found."
        case .tabNotFound:
            "The requested tab could not be found."
        }
    }
}

struct LoadedTabSession {
    let tabs: [TabRecord]
    let selected: UUID?
    let selectedUngrouped: UUID?
}

/// Persists the tab strip for relaunch restore. Private tabs are filtered out
/// at every write path; a low-level DEBUG assertion trips if one ever slips
/// past the filter into the persistence write itself.
@MainActor
final class TabStore {
    private enum Limits {
        static let records = 5000
    }

    /// Fixed key for the single strip snapshot row.
    private static let sessionRowID = UUID(uuid: (0xA0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    /// Retained so the container outlives any context derived from it; a
    /// temporary database would otherwise deallocate while the store is in use.
    private let database: OuterViewDatabase

    init(database: OuterViewDatabase) {
        self.database = database
    }

    private var context: ModelContext {
        database.context
    }

    /// Persists a tab's current state. An existing row keeps its identity and
    /// `createdAt`; a new row is created when the id is unknown. Private tabs
    /// are dropped.
    func upsertTab(_ tab: TabRecord) throws {
        guard !tab.isPrivate else { return }
        // Cap precedes the insert so overflow rows never reach CloudKit.
        if try record(id: tab.id) == nil {
            let order = try snapshotOrder()
            if !order.contains(tab.id), order.count >= Limits.records {
                return
            }
        }
        try insertOrUpdate(tab)
        try ensureSnapshotContains(tab.id)
        try context.save()
    }

    /// Deletes the row and removes the tab from the snapshot, clearing the
    /// selection when it pointed at the deleted tab.
    func deleteTab(id: UUID) throws {
        let deletedGroupID = try record(id: id)?.groupId
        if let record = try self.record(id: id) {
            context.delete(record)
        }
        if let deletedGroupID, let ownerGroup = try group(id: deletedGroupID), ownerGroup.selectedTabId == id {
            ownerGroup.selectedTabId = nil
        }
        if let snapshot = try snapshotRow() {
            let order = Self.decodeOrder(of: snapshot).filter { $0 != id }
            snapshot.tabIds = order
            snapshot.tabIdsEncoded = Self.encodeOrder(order)
            if snapshot.selectedTabId == id {
                snapshot.selectedTabId = nil
            }
            if snapshot.selectedUngroupedTabId == id {
                snapshot.selectedUngroupedTabId = nil
            }
        }
        try context.save()
    }

    /// Rewrites the strip order, keeping the current selection.
    func reorder(tabs: [TabRecord]) throws {
        let ids = tabs.filter { !$0.isPrivate }.map(\.id)
        try writeSnapshot(tabIds: ids, selectedTabId: snapshotRow()?.selectedTabId)
    }

    /// Updates the selection without touching the strip order.
    func select(id: UUID) throws {
        try updateScopeSelection(forSelectedID: id)
        try writeSnapshot(
            tabIds: snapshotOrder(),
            selectedTabId: id
        )
    }

    /// Saves the whole strip: private tabs are dropped deterministically,
    /// every remaining tab is persisted, and the snapshot stores the exact
    /// order plus the selection.
    func saveSession(tabs: [TabRecord], selected: UUID?) throws {
        let persistable = tabs.filter { !$0.isPrivate }
        // Cap precedes the insert so overflow rows never reach CloudKit.
        let capped = Array(persistable.prefix(Limits.records))
        for tab in capped {
            try insertOrUpdate(tab)
        }
        if let selected, let selectedTab = capped.first(where: { $0.id == selected }), let gid = selectedTab.groupId, let grp = try group(id: gid) {
            grp.selectedTabId = selected
        }
        try writeSnapshot(tabIds: capped.map(\.id), selectedTabId: selected, tabs: capped)
    }

    /// Restores the strip in saved order. Ids without a persisted row and a
    /// selection that no longer resolves are dropped.
    func loadSession() -> (tabs: [TabRecord], selected: UUID?) {
        let extended = loadExtendedSession()
        return (extended.tabs, extended.selected)
    }

    /// Restores strip order, global selection, and remembered ungrouped selection.
    func loadExtendedSession() -> LoadedTabSession {
        let snapshot: TabSession?
        do {
            snapshot = try snapshotRow()
        } catch {
            Logger(subsystem: "com.volcrypt.OuterView", category: "Persistence")
                .error("loadSession failed: \(error.localizedDescription, privacy: .public)")
            return LoadedTabSession(tabs: [], selected: nil, selectedUngrouped: nil)
        }
        guard let snapshot else {
            return LoadedTabSession(tabs: [], selected: nil, selectedUngrouped: nil)
        }
        let orderedIds: [UUID] = Self.decodeOrder(of: snapshot)
        var byID: [UUID: TabRecord] = [:]
        for record in allRecords() {
            byID[record.id] = record
        }
        var didScrub = false
        let tabs = orderedIds.compactMap { byID[$0] }.map { record -> TabRecord in
            // Rows written before the scheme allowlist may still hold a
            // rejected URL; scrub them so restore never reloads it.
            if let url = record.url, !URLNormalizer.isLoadable(url) {
                record.url = nil
                record.title = nil
                didScrub = true
            }
            return record
        }
        if didScrub {
            do {
                try context.save()
            } catch {
                Logger(subsystem: "com.volcrypt.OuterView", category: "Persistence")
                    .error("loadSession scrub save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        let selected = snapshot.selectedTabId.flatMap { selectedID in
            tabs.first { $0.id == selectedID }?.id
        }
        let selectedUngrouped = snapshot.selectedUngroupedTabId.flatMap { ungroupedID in
            tabs.first { $0.id == ungroupedID && $0.groupId == nil }?.id
        }
        return LoadedTabSession(tabs: tabs, selected: selected, selectedUngrouped: selectedUngrouped)
    }

    // MARK: - Groups

    @discardableResult
    func createGroup(name: String) throws -> TabGroup {
        let clean = try Self.normalizedGroupName(name)
        let nextOrder = (fetchGroups().map(\.sortOrder).max() ?? -1) + 1
        let group = TabGroup(name: clean, createdAt: Date(), sortOrder: nextOrder)
        context.insert(group)
        try context.save()
        return group
    }

    func fetchGroups() -> [TabGroup] {
        let descriptor = FetchDescriptor<TabGroup>(
            sortBy: [
                SortDescriptor(\.sortOrder, order: .forward),
                SortDescriptor(\.createdAt, order: .forward)
            ]
        )
        do {
            return try context.fetch(descriptor)
        } catch {
            Logger(subsystem: "com.volcrypt.OuterView", category: "Persistence")
                .error("fetchGroups failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    func renameGroup(id: UUID, name: String) throws {
        let clean = try Self.normalizedGroupName(name)
        guard let group = try group(id: id) else {
            throw TabStoreError.groupNotFound
        }
        group.name = clean
        try context.save()
    }

    func reorderGroups(orderedIDs: [UUID]) throws {
        let existing = fetchGroups()
        guard !existing.isEmpty else { return }
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var seen = Set<UUID>()
        var ordered: [TabGroup] = []
        for id in orderedIDs {
            guard let group = byID[id], !seen.contains(id) else { continue }
            seen.insert(id)
            ordered.append(group)
        }
        for group in existing where !seen.contains(group.id) {
            ordered.append(group)
        }
        for (index, group) in ordered.enumerated() {
            group.sortOrder = index
        }
        try context.save()
    }

    func updateGroupSelectedTab(groupId: UUID, selectedTabId: UUID?) throws {
        guard let group = try group(id: groupId) else {
            throw TabStoreError.groupNotFound
        }
        if let selectedTabId,
           let tab = try record(id: selectedTabId),
           tab.groupId == groupId
        {
            group.selectedTabId = selectedTabId
        } else {
            group.selectedTabId = nil
        }
        try context.save()
    }

    func deleteGroup(id: UUID, closeTabs: Bool = false) throws {
        guard let group = try group(id: id) else { return }
        let members = allRecords().filter { $0.groupId == id }
        if closeTabs {
            let memberIDs = Set(members.map(\.id))
            for record in members {
                context.delete(record)
            }
            if let snapshot = try snapshotRow() {
                let order = Self.decodeOrder(of: snapshot).filter { !memberIDs.contains($0) }
                snapshot.tabIds = order
                snapshot.tabIdsEncoded = Self.encodeOrder(order)
                if let sel = snapshot.selectedTabId, memberIDs.contains(sel) {
                    snapshot.selectedTabId = nil
                }
            }
        } else {
            for record in members {
                record.groupId = nil
            }
        }
        context.delete(group)
        try context.save()
    }

    func assignTab(id: UUID, toGroup groupId: UUID?) throws {
        if let groupId, try group(id: groupId) == nil {
            throw TabStoreError.groupNotFound
        }
        guard let record = try record(id: id) else {
            throw TabStoreError.tabNotFound
        }
        let previousGroupID = record.groupId
        record.groupId = groupId
        if let previousGroupID, previousGroupID != groupId,
           let oldGroup = try group(id: previousGroupID),
           oldGroup.selectedTabId == id
        {
            oldGroup.selectedTabId = nil
        }
        if groupId != nil, let snapshot = try snapshotRow(), snapshot.selectedUngroupedTabId == id {
            snapshot.selectedUngroupedTabId = nil
        }
        try context.save()
    }

    // MARK: - Private

    private static func encodeOrder(_ ids: [UUID]) -> String {
        ids.map(\.uuidString).joined(separator: ",")
    }

    private static func decodeOrder(_ encoded: String) -> [UUID] {
        encoded.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }

    /// Single order source: encoded wins when present, legacy pre-migration only.
    private static func decodeOrder(of snapshot: TabSession) -> [UUID] {
        // Encoded order wins when present; empty means a pre-migration row
        // that still reads the legacy array field.
        snapshot.tabIdsEncoded.isEmpty ? snapshot.tabIds : decodeOrder(snapshot.tabIdsEncoded)
    }

    /// Convenience over decodeOrder(of:) for the current snapshot row.
    private func snapshotOrder() throws -> [UUID] {
        guard let snapshot = try snapshotRow() else { return [] }
        return Self.decodeOrder(of: snapshot)
    }

    private static func normalizedGroupName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TabStoreError.invalidGroupName }
        return String(trimmed.prefix(TabGroup.maxNameLength))
    }

    private func group(id: UUID) throws -> TabGroup? {
        var descriptor = FetchDescriptor<TabGroup>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func insertOrUpdate(_ tab: TabRecord) throws {
        assert(!tab.isPrivate, "Private tab reached the persistence write path")
        // Rejected schemes persist as an empty tab so a poisoned URL can
        // never reload across launches.
        let sanitizedURL: URL? = tab.url.flatMap { URLNormalizer.isLoadable($0) ? $0 : nil }
        let sanitizedTitle: String? = sanitizedURL == nil ? nil : tab.title
        if let existing = try record(id: tab.id) {
            existing.url = sanitizedURL
            existing.title = sanitizedTitle
            existing.lastActiveAt = tab.lastActiveAt
            existing.groupId = tab.groupId
            existing.parentTabID = tab.parentTabID
        } else {
            context.insert(
                TabRecord(
                    id: tab.id,
                    url: sanitizedURL,
                    title: sanitizedTitle,
                    isPrivate: false,
                    createdAt: tab.createdAt,
                    lastActiveAt: tab.lastActiveAt,
                    groupId: tab.groupId,
                    parentTabID: tab.parentTabID
                )
            )
        }
    }

    private func ensureSnapshotContains(_ id: UUID) throws {
        if let snapshot = try snapshotRow() {
            var order = Self.decodeOrder(of: snapshot)
            guard !order.contains(id) else {
                if snapshot.tabIdsEncoded.isEmpty {
                    snapshot.tabIdsEncoded = Self.encodeOrder(order)
                }
                return
            }
            guard order.count < Limits.records else { return }
            order.append(id)
            snapshot.tabIds = order
            snapshot.tabIdsEncoded = Self.encodeOrder(order)
            return
        }
        context.insert(
            TabSession(
                id: Self.sessionRowID,
                tabIds: [id],
                selectedTabId: nil,
                tabIdsEncoded: Self.encodeOrder([id])
            )
        )
    }

    private func updateScopeSelection(forSelectedID id: UUID) throws {
        guard let tab = try record(id: id) else { return }
        if let gid = tab.groupId, let ownerGroup = try group(id: gid) {
            ownerGroup.selectedTabId = id
        }
    }

    private func writeSnapshot(
        tabIds: [UUID],
        selectedTabId: UUID?,
        tabs: [TabRecord]? = nil
    ) throws {
        let capped = Array(tabIds.prefix(Limits.records))
        let snapshot: TabSession
        if let existing = try snapshotRow() {
            snapshot = existing
        } else {
            snapshot = TabSession(id: Self.sessionRowID, tabIds: [], selectedTabId: nil)
            context.insert(snapshot)
        }
        snapshot.tabIds = capped
        snapshot.tabIdsEncoded = Self.encodeOrder(capped)
        // Private or missing selections never persist: only an id present in
        // the filtered strip survives the write.
        let validSelected = selectedTabId.flatMap { capped.contains($0) ? $0 : nil }
        snapshot.selectedTabId = validSelected
        if let validSelected {
            let resolvedGroupID: UUID? = if let tabs, let matching = tabs.first(where: { $0.id == validSelected }) {
                matching.groupId
            } else {
                try record(id: validSelected)?.groupId
            }
            if resolvedGroupID == nil {
                snapshot.selectedUngroupedTabId = validSelected
            }
        }
        try context.save()
    }

    private func record(id: UUID) throws -> TabRecord? {
        var descriptor = FetchDescriptor<TabRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func snapshotRow() throws -> TabSession? {
        let rowID = Self.sessionRowID
        var descriptor = FetchDescriptor<TabSession>(predicate: #Predicate { $0.id == rowID })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func allRecords() -> [TabRecord] {
        var descriptor = FetchDescriptor<TabRecord>()
        descriptor.fetchLimit = Limits.records
        do {
            return try context.fetch(descriptor)
        } catch {
            Logger(subsystem: "com.volcrypt.OuterView", category: "Persistence")
                .error("allRecords failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }
}
