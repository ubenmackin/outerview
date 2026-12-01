// Tests — Comprehensive persistence, isolation, and UI coordinator coverage for Safari-parity Tab Groups.

@testable import OuterView
import SwiftData
import UIKit
import XCTest

@MainActor
final class TabGroupTests: XCTestCase {
    private func makeDatabase() throws -> OuterViewDatabase {
        try OuterViewDatabase(inMemory: true)
    }

    private func makeRoot() throws -> BrowserRootViewController {
        let database = try makeDatabase()
        let suiteName = "TabGroupTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        let root = BrowserRootViewController(database: database, defaults: defaults)
        TestWindow.attach(root)
        root.view.layoutIfNeeded()
        return root
    }

    private func url(_ path: String) -> URL {
        URL(string: "https://example.com/\(path)")!
    }

    private func tab(_ name: String, groupId: UUID? = nil) -> TabRecord {
        TabRecord(url: url(name.lowercased()), title: name, isPrivate: false, groupId: groupId)
    }

    private func item(_ name: String, groupId: UUID? = nil, isPrivate: Bool = false) -> TabOverviewItem {
        TabOverviewItem(
            title: name,
            host: "example.com",
            url: url(name.lowercased()),
            isPrivate: isPrivate,
            groupId: groupId
        )
    }

    // MARK: - Persistence & Schema

    func testCreateGroupClampsToMaxLength() throws {
        let store = try TabStore(database: makeDatabase())
        let group = try store.createGroup(name: String(repeating: "x", count: 40))
        XCTAssertEqual(group.name.count, TabGroup.maxNameLength)
        XCTAssertEqual(store.fetchGroups().map(\.id), [group.id])
    }

    func testCreateGroupRejectsEmptyName() throws {
        let store = try TabStore(database: makeDatabase())
        XCTAssertThrowsError(try store.createGroup(name: "")) { error in
            XCTAssertEqual(error as? TabStoreError, .invalidGroupName)
        }
        XCTAssertThrowsError(try store.createGroup(name: "   \n  ")) { error in
            XCTAssertEqual(error as? TabStoreError, .invalidGroupName)
        }
        XCTAssertTrue(store.fetchGroups().isEmpty)
    }

    func testFetchGroupsOrdersBySortOrderThenCreation() throws {
        let database = try makeDatabase()
        let base = Date(timeIntervalSince1970: 1000)
        database.context.insert(TabGroup(name: "Second", createdAt: base.addingTimeInterval(10), sortOrder: 0))
        database.context.insert(TabGroup(name: "First", createdAt: base, sortOrder: 0))
        database.context.insert(TabGroup(name: "Third", createdAt: base.addingTimeInterval(20), sortOrder: 0))
        try database.context.save()
        let store = TabStore(database: database)
        XCTAssertEqual(store.fetchGroups().map(\.name), ["First", "Second", "Third"])
    }

    func testReorderGroupsPersistsCustomOrder() throws {
        let store = try TabStore(database: makeDatabase())
        let g1 = try store.createGroup(name: "Alpha")
        let g2 = try store.createGroup(name: "Beta")
        let g3 = try store.createGroup(name: "Gamma")
        try store.reorderGroups(orderedIDs: [g3.id, g1.id, g2.id])
        XCTAssertEqual(store.fetchGroups().map(\.id), [g3.id, g1.id, g2.id])
    }

    func testRenameGroupClampsRejectsAndRequiresExisting() throws {
        let store = try TabStore(database: makeDatabase())
        let group = try store.createGroup(name: "Work")
        try store.renameGroup(id: group.id, name: "Personal")
        XCTAssertEqual(store.fetchGroups().first?.name, "Personal")
        try store.renameGroup(id: group.id, name: String(repeating: "y", count: 50))
        XCTAssertEqual(store.fetchGroups().first?.name.count, TabGroup.maxNameLength)
        XCTAssertThrowsError(try store.renameGroup(id: group.id, name: "  ")) { error in
            XCTAssertEqual(error as? TabStoreError, .invalidGroupName)
        }
        XCTAssertThrowsError(try store.renameGroup(id: UUID(), name: "Ghost")) { error in
            XCTAssertEqual(error as? TabStoreError, .groupNotFound)
        }
    }

    func testDeleteGroupOrphansMembersButKeepsTabsOpen() throws {
        let store = try TabStore(database: makeDatabase())
        let keep = try store.createGroup(name: "Keep")
        let drop = try store.createGroup(name: "Drop")
        let memberA = tab("A", groupId: drop.id)
        let memberB = tab("B", groupId: drop.id)
        let other = tab("C", groupId: keep.id)
        let plain = tab("D")
        try store.saveSession(tabs: [memberA, memberB, other, plain], selected: memberA.id)
        try store.deleteGroup(id: drop.id)
        XCTAssertEqual(store.fetchGroups().map(\.id), [keep.id])
        let (tabs, _) = store.loadSession()
        XCTAssertEqual(tabs.count, 4)
        let byID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        XCTAssertNil(byID[memberA.id]?.groupId)
        XCTAssertNil(byID[memberB.id]?.groupId)
        XCTAssertEqual(byID[other.id]?.groupId, keep.id)
        XCTAssertNil(byID[plain.id]?.groupId)
    }

    func testDeleteGroupWithCloseTabsRemovesGroupMembersOnly() throws {
        let store = try TabStore(database: makeDatabase())
        let keep = try store.createGroup(name: "Keep")
        let drop = try store.createGroup(name: "Drop")
        let memberA = tab("A", groupId: drop.id)
        let memberB = tab("B", groupId: drop.id)
        let other = tab("C", groupId: keep.id)
        let plain = tab("D")
        try store.saveSession(tabs: [memberA, memberB, other, plain], selected: memberA.id)
        try store.deleteGroup(id: drop.id, closeTabs: true)
        XCTAssertEqual(store.fetchGroups().map(\.id), [keep.id])
        let (tabs, selected) = store.loadSession()
        XCTAssertEqual(tabs.map(\.id), [other.id, plain.id])
        XCTAssertNil(selected)
    }

    func testAssignTabValidatesGroupAndTab() throws {
        let store = try TabStore(database: makeDatabase())
        let group = try store.createGroup(name: "Work")
        let other = try store.createGroup(name: "Other")
        let record = tab("A")
        try store.saveSession(tabs: [record], selected: record.id)
        try store.assignTab(id: record.id, toGroup: group.id)
        XCTAssertEqual(store.loadSession().tabs.first?.groupId, group.id)
        try store.assignTab(id: record.id, toGroup: other.id)
        XCTAssertEqual(store.loadSession().tabs.first?.groupId, other.id)
        try store.assignTab(id: record.id, toGroup: nil)
        XCTAssertNil(store.loadSession().tabs.first?.groupId)
        XCTAssertThrowsError(try store.assignTab(id: record.id, toGroup: UUID())) { error in
            XCTAssertEqual(error as? TabStoreError, .groupNotFound)
        }
        XCTAssertThrowsError(try store.assignTab(id: UUID(), toGroup: group.id)) { error in
            XCTAssertEqual(error as? TabStoreError, .tabNotFound)
        }
    }

    func testSessionRestorePreservesMembershipsAndPerScopeSelection() throws {
        let database = try makeDatabase()
        let store = TabStore(database: database)
        let group = try store.createGroup(name: "Work")
        let grouped = tab("A", groupId: group.id)
        let ungrouped = tab("B")
        try store.saveSession(tabs: [grouped, ungrouped], selected: ungrouped.id)
        try store.saveSession(tabs: [grouped, ungrouped], selected: grouped.id)
        let reloaded = TabStore(database: database)
        let extended = reloaded.loadExtendedSession()
        XCTAssertEqual(extended.selected, grouped.id)
        XCTAssertEqual(extended.selectedUngrouped, ungrouped.id)
        XCTAssertEqual(reloaded.fetchGroups().first?.selectedTabId, grouped.id)
        let byID = Dictionary(uniqueKeysWithValues: extended.tabs.map { ($0.id, $0) })
        XCTAssertEqual(byID[grouped.id]?.groupId, group.id)
        XCTAssertNil(byID[ungrouped.id]?.groupId)
    }

    // MARK: - Scope Partitioning & Derivation

    func testGroupCapsuleItemsIncludesEmptyGroupsAndCountsUngrouped() {
        let work = TabGroup(name: "Work")
        let empty = TabGroup(name: "Empty")
        let play = TabGroup(name: "Play")
        let tabs = [
            item("A", groupId: work.id),
            item("B", groupId: work.id),
            item("C", groupId: play.id),
            item("D")
        ]
        let capsule = TabOverviewViewController.groupCapsuleItems(groups: [work, empty, play], tabs: tabs)
        XCTAssertEqual(capsule.count, 4)
        XCTAssertNil(capsule[0].id)
        XCTAssertEqual(capsule[0].title, "All")
        XCTAssertEqual(capsule[0].count, 1)
        XCTAssertEqual(capsule[1], GroupCapsuleItem(id: work.id, title: "Work", count: 2))
        XCTAssertEqual(capsule[2], GroupCapsuleItem(id: empty.id, title: "Empty", count: 0))
        XCTAssertEqual(capsule[3], GroupCapsuleItem(id: play.id, title: "Play", count: 1))
    }

    func testVisibleTabsIsolatesScopesAndComposesWithQuery() {
        let group = TabGroup(name: "Work")
        let other = TabGroup(name: "Other")
        let tabs = [
            item("Apple", groupId: group.id),
            item("Apricot", groupId: other.id),
            item("Apple Pie"),
            item("Apple Private", groupId: group.id, isPrivate: true)
        ]
        let filtered = TabOverviewViewController.visibleTabs(tabs, mode: .standard, query: "", groupId: group.id)
        XCTAssertEqual(filtered.map(\.title), ["Apple"])
        let queried = TabOverviewViewController.visibleTabs(tabs, mode: .standard, query: "apricot", groupId: other.id)
        XCTAssertEqual(queried.map(\.title), ["Apricot"])
        let mismatched = TabOverviewViewController.visibleTabs(tabs, mode: .standard, query: "apple", groupId: other.id)
        XCTAssertTrue(mismatched.isEmpty)
        let ungrouped = TabOverviewViewController.visibleTabs(tabs, mode: .standard, query: "", groupId: nil)
        XCTAssertEqual(ungrouped.map(\.title), ["Apple Pie"])
        let privateFiltered = TabOverviewViewController.visibleTabs(tabs, mode: .privateMode, query: "", groupId: group.id)
        XCTAssertEqual(privateFiltered.map(\.title), ["Apple Private"])
    }

    func testMembersFiltersUngroupedAndNamedGroup() {
        let group = TabGroup(name: "Work")
        let other = TabGroup(name: "Other")
        let tabs = [
            item("A", groupId: group.id),
            item("B", groupId: other.id),
            item("C")
        ]
        XCTAssertEqual(
            TabOverviewViewController.members(tabs: tabs, of: group.id).map(\.title),
            ["A"]
        )
        XCTAssertEqual(
            TabOverviewViewController.members(tabs: tabs, of: nil).map(\.title),
            ["C"]
        )
    }

    // MARK: - End-to-End Safari Coordinator Workflows

    func testCreateEmptyGroupSeedsStartPageExpandsPickerBarAndSelectsIt() throws {
        let root = try makeRoot()
        root.setOverviewVisible(true)
        root.view.layoutIfNeeded()
        let initialButtonCount = root.overviewController.pickerBar.segmentButtons.count
        XCTAssertEqual(initialButtonCount, 2)

        root.tabOverview(root.overviewController, didCreateGroup: "Work", withTabIDs: [])
        root.overviewController.view.layoutIfNeeded()

        let createdGroup = try XCTUnwrap(root.tabStore?.fetchGroups().first)
        XCTAssertEqual(createdGroup.name, "Work")
        XCTAssertEqual(root.activeScope, .group(createdGroup.id))
        XCTAssertEqual(root.overviewController.selectedGroupID, createdGroup.id)
        XCTAssertEqual(root.overviewController.pickerBar.segmentButtons.count, 3)
        XCTAssertEqual(root.overviewController.pickerBar.activeIndex, 2)
        XCTAssertEqual(root.overviewController.visibleItems.count, 1)
        XCTAssertEqual(root.overviewController.visibleItems.first?.groupId, createdGroup.id)
        XCTAssertEqual(root.selectedTabID, root.overviewController.visibleItems.first?.id)
    }

    func testCreateGroupWithStandardTabsDoesNotStealFromExistingGroups() throws {
        let root = try makeRoot()
        // Seed Work group with 2 tabs
        let workGroup = try XCTUnwrap(root.tabStore?.createGroup(name: "Work"))
        root.switchToGroup(workGroup.id)
        root.loadActivePage(url("work-1"))
        root.createNewTabInCurrentScope()
        root.loadActivePage(url("work-2"))
        let workTabIDs = Set(root.tabs.filter { $0.groupId == workGroup.id }.map(\.id))
        XCTAssertEqual(workTabIDs.count, 2)

        // Switch back to ungrouped standard tabs and open 2 ungrouped tabs
        root.switchToStandardMode()
        root.loadActivePage(url("std-1"))
        root.createNewTabInCurrentScope()
        root.loadActivePage(url("std-2"))
        let ungroupedIDs = Set(root.tabs.filter { !$0.isPrivate && $0.groupId == nil }.map(\.id))
        XCTAssertEqual(ungroupedIDs.count, 2)

        // Open overview on standard ungrouped tabs and trigger "New Tab Group with 2 Tabs"
        root.setOverviewVisible(true)
        root.overviewController.handleGroupsSheetAction(.createGroup(name: "Personal", withAllStandardTabs: true))

        let groups = root.tabStore?.fetchGroups() ?? []
        let personalGroup = try XCTUnwrap(groups.first(where: { $0.name == "Personal" }))

        // Work tabs MUST still belong to Work!
        let remainingWorkIDs = Set(root.tabs.filter { $0.groupId == workGroup.id }.map(\.id))
        XCTAssertEqual(remainingWorkIDs, workTabIDs)

        // Only ungrouped tabs moved into Personal!
        let personalIDs = Set(root.tabs.filter { $0.groupId == personalGroup.id }.map(\.id))
        XCTAssertEqual(personalIDs, ungroupedIDs)
    }

    func testNewTabInActiveGroupInheritsGroupAndExitsOverview() throws {
        let root = try makeRoot()
        root.setOverviewVisible(true)
        root.tabOverview(root.overviewController, didCreateGroup: "Research", withTabIDs: [])
        let group = try XCTUnwrap(root.tabStore?.fetchGroups().first)
        XCTAssertEqual(root.tabs.filter { $0.groupId == group.id }.count, 1)

        // Request a new tab from Tab Overview while viewing "Research"
        root.tabOverviewDidRequestNewTab(root.overviewController, inScope: .group(group.id))

        XCTAssertFalse(root.isOverviewVisible)
        XCTAssertEqual(root.activeScope, .group(group.id))
        let groupTabs = root.tabs.filter { $0.groupId == group.id }
        XCTAssertEqual(groupTabs.count, 2)
        XCTAssertEqual(root.selectedTabID, groupTabs.last?.id)
    }

    func testOpenInNewTabInheritsGroupMembership() throws {
        let root = try makeRoot()
        let group = try XCTUnwrap(root.tabStore?.createGroup(name: "Docs"))
        root.switchToGroup(group.id)
        root.openInNewTab(url: url("child-doc"), background: true)
        let groupTabs = root.tabs.filter { $0.groupId == group.id }
        XCTAssertEqual(groupTabs.count, 2)
        XCTAssertTrue(groupTabs.contains(where: { $0.url == url("child-doc") }))
    }

    func testCloseAllTabsInGroupLeavesOtherGroupsAndUngroupedUntouched() throws {
        let root = try makeRoot()
        let ungroupedTabID = try XCTUnwrap(root.selectedTabID)
        let work = try XCTUnwrap(root.tabStore?.createGroup(name: "Work"))
        let trip = try XCTUnwrap(root.tabStore?.createGroup(name: "Trip"))

        root.switchToGroup(work.id)
        root.createNewTabInCurrentScope()
        let workTabIDs = Set(root.tabs.filter { $0.groupId == work.id }.map(\.id))
        XCTAssertEqual(workTabIDs.count, 2)

        root.switchToGroup(trip.id)
        root.createNewTabInCurrentScope()
        XCTAssertEqual(root.tabs.filter { $0.groupId == trip.id }.count, 2)

        // Close all tabs inside Trip only
        root.closeAllTabs(inScope: .group(trip.id))

        // Work and ungrouped tabs MUST survive untouched!
        XCTAssertEqual(Set(root.tabs.filter { $0.groupId == work.id }.map(\.id)), workTabIDs)
        XCTAssertTrue(root.tabs.contains(where: { $0.id == ungroupedTabID && $0.groupId == nil }))
        // Trip gets 1 fresh replacement Start Page tab in Trip
        let remainingTrip = root.tabs.filter { $0.groupId == trip.id }
        XCTAssertEqual(remainingTrip.count, 1)
        XCTAssertNil(remainingTrip.first?.url)
        XCTAssertEqual(root.selectedTabID, remainingTrip.first?.id)
    }

    func testSwitchingBetweenGroupsRestoresRememberedSelectedTab() throws {
        let root = try makeRoot()
        let ungroupedFirst = try XCTUnwrap(root.selectedTabID)
        root.createNewTabInCurrentScope()
        let ungroupedSecond = try XCTUnwrap(root.selectedTabID)
        XCTAssertNotEqual(ungroupedFirst, ungroupedSecond)

        let work = try XCTUnwrap(root.tabStore?.createGroup(name: "Work"))
        root.switchToGroup(work.id)
        let workFirst = try XCTUnwrap(root.selectedTabID)
        root.createNewTabInCurrentScope()
        let workSecond = try XCTUnwrap(root.selectedTabID)
        root.selectTab(id: workFirst)

        // Switch back to Standard -> restores ungroupedSecond
        root.switchToStandardMode()
        XCTAssertEqual(root.selectedTabID, ungroupedSecond)

        // Switch back to Work -> restores workFirst (not workSecond!)
        root.switchToGroup(work.id)
        XCTAssertEqual(root.selectedTabID, workFirst)
        XCTAssertNotEqual(workFirst, workSecond)
    }

    func testScopedTabReorderPreservesOtherGroupsOrder() {
        let g1 = UUID()
        let g2 = UUID()
        let s1 = UUID()
        let w1 = UUID()
        let o1 = UUID()
        let w2 = UUID()
        let current = [s1, w1, o1, w2]
        let scopes: [UUID: TabScope] = [
            s1: .standard,
            w1: .group(g1),
            o1: .group(g2),
            w2: .group(g1)
        ]
        let spliced = TabOverviewViewController.spliceScopedTabOrder(
            currentIDs: current,
            scopeByID: scopes,
            orderedIDs: [w2, w1],
            scope: .group(g1)
        )
        XCTAssertEqual(spliced, [w2, w1, s1, o1])
    }

    func testTabStripFiltersStrictlyToActiveGroup() throws {
        let database = try makeDatabase()
        let root = BrowserRootViewController(database: database)
        let regularFrame = CGRect(x: 0, y: 0, width: 951, height: 669)
        TestWindow.attach(root, frame: regularFrame)
        root.traitOverrides.horizontalSizeClass = .regular
        root.view.layoutIfNeeded()
        root.applyChromePlacement(for: .regular)

        // Create 2 ungrouped tabs
        root.createNewTabInCurrentScope()
        XCTAssertEqual(root.tabStripView.displayedTabs.count, 2)

        // Create Work group with 2 tabs -> strip shows ONLY Work's 2 tabs (not 4!)
        let work = try XCTUnwrap(root.tabStore?.createGroup(name: "Work"))
        root.switchToGroup(work.id)
        XCTAssertTrue(root.tabStripView.isHidden) // Only 1 tab in Work so far
        root.createNewTabInCurrentScope()
        XCTAssertFalse(root.tabStripView.isHidden)
        XCTAssertEqual(root.tabStripView.displayedTabs.count, 2)
        XCTAssertTrue(root.tabStripView.displayedTabs.allSatisfy { $0.groupId == work.id })
    }

    func testScopeIsolationHolds() {
        let group = TabGroup(name: "Work")
        let tabs = [
            item("Grouped", groupId: group.id),
            item("Ungrouped"),
            item("Private", isPrivate: true),
            item("PrivateGrouped", groupId: group.id, isPrivate: true)
        ]
        let (standard, privateCount) = TabOverviewViewController.counts(tabs)
        XCTAssertEqual(standard, 1)
        XCTAssertEqual(privateCount, 2)
        let snapshot = TabOverviewViewController.tabs(tabs, in: .standard)
        XCTAssertFalse(snapshot.contains(where: \.isPrivate))
        XCTAssertEqual(snapshot.count, 2)
        let ungrouped = TabOverviewViewController.tabsInScope(tabs, scope: .standard)
        XCTAssertEqual(ungrouped.map(\.title), ["Ungrouped"])
    }

    func testEmptyGroupsRender() {
        let empty = TabGroup(name: "Empty")
        let work = TabGroup(name: "Work")
        let tabs = [item("A", groupId: work.id)]
        let capsule = TabOverviewViewController.groupCapsuleItems(groups: [work, empty], tabs: tabs)
        XCTAssertEqual(capsule.count, 3)
        let emptyItem = capsule.first(where: { $0.id == empty.id })
        XCTAssertNotNil(emptyItem)
        XCTAssertEqual(emptyItem?.count, 0)
        XCTAssertEqual(emptyItem?.title, "Empty")
    }

    func testNewTabInheritsGroup() throws {
        let root = try makeRoot()
        let group = try XCTUnwrap(root.tabStore?.createGroup(name: "Docs"))
        root.switchToGroup(group.id)
        XCTAssertEqual(root.activeScope, .group(group.id))
        root.createNewTabInCurrentScope()
        let created = try XCTUnwrap(root.tabs.last)
        XCTAssertEqual(created.groupId, group.id)
        XCTAssertEqual(created.groupId, root.activeScope.groupID)
    }
}
