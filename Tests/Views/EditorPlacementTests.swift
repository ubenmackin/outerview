// Editor — Placement, floating regular popover card, Favorites/Suggestions switching, and outside-tap tests.

@testable import OuterView
import UIKit
import XCTest

@MainActor
final class EditorPlacementTests: XCTestCase {
    private func makeEditor(
        placement: ChromePlacement = .compact,
        frame: CGRect = TestWindow.defaultFrame
    ) -> AddressEditorView {
        let editor = AddressEditorView()
        editor.frame = CGRect(origin: .zero, size: frame.size)
        TestWindow.attach(editor, frame: frame)
        editor.frame = CGRect(origin: .zero, size: frame.size)
        editor.applyPlacement(for: placement)
        editor.layoutIfNeeded()
        return editor
    }

    private struct RegularRootFixture {
        let parent: UIViewController
        let root: BrowserRootViewController
        let tabID: UUID
    }

    private func makeRegularRootWithLoadedTab() throws -> RegularRootFixture {
        let database = try OuterViewDatabase(inMemory: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let root = BrowserRootViewController(database: database, defaults: defaults)
        let parent = UIViewController()
        let innerFrame = CGRect(x: 0, y: 0, width: 951, height: 669)
        TestWindow.attach(parent, frame: innerFrame)
        parent.addChild(root)
        root.traitOverrides.horizontalSizeClass = .regular
        parent.view.addSubview(root.view)
        root.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.view.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor),
            root.view.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor),
            root.view.topAnchor.constraint(equalTo: parent.view.topAnchor),
            root.view.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor)
        ])
        root.didMove(toParent: parent)
        parent.view.layoutIfNeeded()

        let url = try XCTUnwrap(URL(string: "https://www.apple.com"))
        let record = TabRecord(url: url, title: "Apple", isPrivate: false)
        root.tabs = [record]
        root.tabPool.create(record)
        root.selectedTabID = record.id
        root.displaySelectedTabForTest(id: record.id)
        root.applyStructuralLayout()
        root.view.layoutIfNeeded()
        return RegularRootFixture(parent: parent, root: root, tabID: record.id)
    }

    func testCompactKeepsBottomDockAboveKeyboard() {
        let editor = makeEditor(placement: .compact)
        XCTAssertEqual(editor.chromePlacement, .compact)
        XCTAssertFalse(editor.isDimVisible)
        XCTAssertFalse(editor.isDismissVisible)
        XCTAssertFalse(editor.isOutsideDismissEnabled)
        XCTAssertFalse(editor.areFavoritesVisible)
        XCTAssertTrue(editor.isCompactLayoutActive)
        XCTAssertFalse(editor.isRegularLayoutActive)
        XCTAssertFalse(editor.isSuggestionsHeightCapped)
    }

    func testRegularShowsFloatingBlurredPopoverWithoutDimOrBlueCheck() {
        let innerFrame = CGRect(x: 0, y: 0, width: 951, height: 669)
        let editor = makeEditor(placement: .regular, frame: innerFrame)
        XCTAssertEqual(editor.chromePlacement, .regular)
        XCTAssertTrue(editor.isRegularLayoutActive)
        XCTAssertFalse(editor.isCompactLayoutActive)
        XCTAssertFalse(editor.isDimVisible)
        XCTAssertFalse(editor.isDismissVisible)
        XCTAssertTrue(editor.isOutsideDismissEnabled)
    }

    func testSuggestionsTableCappedAt420OnRegular() {
        XCTAssertEqual(AddressEditorView.suggestionsMaxHeight, 420)
        let editor = makeEditor(placement: .compact)
        XCTAssertFalse(editor.isSuggestionsHeightCapped)
        editor.applyPlacement(for: .regular)
        XCTAssertTrue(editor.isSuggestionsHeightCapped)
        XCTAssertEqual(editor.suggestionsMaxHeight, 420)
    }

    func testFieldTextPreservedAcrossPlacementSwaps() {
        let editor = makeEditor(placement: .compact)
        let suggestion = Suggestion(kind: .search(query: "apple"))
        editor.configure(text: "example.com", suggestions: [suggestion], engine: .google)
        let before = editor.fieldText
        XCTAssertEqual(before, "example.com")
        editor.applyPlacement(for: .regular)
        XCTAssertEqual(editor.fieldText, before)
        XCTAssertEqual(editor.suggestions.count, 1)
        editor.applyPlacement(for: .compact)
        XCTAssertEqual(editor.fieldText, before)
        XCTAssertEqual(editor.suggestions.count, 1)
    }

    func testRootStructuralLayoutPropagatesPlacement() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        TestWindow.attach(root)
        root.editorView.configure(text: "example.com", suggestions: [], engine: .google)
        root.editorView.applyPlacement(for: .regular)
        XCTAssertEqual(root.editorView.chromePlacement, .regular)
        root.applyStructuralLayout()
        XCTAssertEqual(root.editorView.chromePlacement, root.chromePlacement)
        XCTAssertEqual(root.editorView.fieldText, "example.com")
    }

    func testStaticsMatchSafariRegularPopoverContract() {
        XCTAssertEqual(TopBarView.barHeight, 84)
        XCTAssertEqual(TabStripView.stripHeight, 44)
        XCTAssertEqual(AddressEditorView.panelMaxWidth, 600)
        XCTAssertEqual(AddressEditorView.panelPreferredHeight, 520)
        XCTAssertEqual(AddressEditorView.panelMargin, 24)
        XCTAssertEqual(AddressEditorView.panelRadius, 28)
        XCTAssertEqual(AddressEditorView.panelTopOffset, 18)
        XCTAssertEqual(AddressEditorView.regularHeaderHeight, 56)
        XCTAssertEqual(AddressEditorView.suggestionsMaxHeight, 420)
    }

    func testRegularPopoverGeometryCentersAt600MaxWidthAlignedWithTopBar() {
        let innerFrame = CGRect(x: 0, y: 0, width: 951, height: 669)
        let editor = makeEditor(placement: .regular, frame: innerFrame)
        XCTAssertTrue(editor.isRegularLayoutActive)
        XCTAssertEqual(editor.panelCornerRadius, AddressEditorView.panelRadius)
        XCTAssertEqual(editor.panelFrame.width, AddressEditorView.panelMaxWidth, accuracy: 1.0)
        XCTAssertEqual(editor.panelFrame.midX, innerFrame.midX, accuracy: 1.0)
        XCTAssertEqual(editor.panelFrame.minY, AddressEditorView.panelTopOffset, accuracy: 1.0)
        // 18 pt top + 28 pt half-header = 46 pt vertical center, matching TopBarView's pill center.
        let headerMidY = editor.panelFrame.minY + AddressEditorView.regularHeaderHeight / 2
        XCTAssertEqual(headerMidY, 46, accuracy: 1.0)
    }

    func testOutsideTapDismissesOnRegularOnly() {
        let innerFrame = CGRect(x: 0, y: 0, width: 951, height: 669)
        let editor = makeEditor(placement: .regular, frame: innerFrame)
        var didDismiss = false
        editor.onDone = { didDismiss = true }
        XCTAssertTrue(editor.isOutsideDismissEnabled)
        editor.performOutsideTap()
        XCTAssertTrue(didDismiss)

        editor.applyPlacement(for: .compact)
        XCTAssertFalse(editor.isOutsideDismissEnabled)
    }

    func testRegularShowsFavoritesWhenIdleAndSwitchesToSuggestionsOnTyping() throws {
        let innerFrame = CGRect(x: 0, y: 0, width: 951, height: 669)
        let editor = makeEditor(placement: .regular, frame: innerFrame)
        let appleURL = try XCTUnwrap(URL(string: "https://www.apple.com"))
        let database = try OuterViewDatabase(inMemory: true)
        let store = BookmarkStore(database: database)
        try store.add(title: "Apple", url: appleURL, isFavorite: true)
        editor.bindFavoritesStore(store)
        editor.reloadFavorites()

        editor.configure(
            text: appleURL.absoluteString,
            suggestions: [],
            engine: .google,
            activeURL: appleURL
        )
        XCTAssertTrue(editor.areFavoritesVisible)
        XCTAssertFalse(editor.areSuggestionsVisible)

        let searchSuggestion = Suggestion(kind: .search(query: "macbook"))
        editor.setSuggestions([searchSuggestion])
        // Still idle (isTypingMode == false) with pre-filled URL: Favorites remain shown.
        XCTAssertTrue(editor.areFavoritesVisible)
        XCTAssertFalse(editor.areSuggestionsVisible)

        // Clearing text with non-empty recent-search suggestions surfaces suggestions.
        editor.configure(text: "", suggestions: [searchSuggestion], engine: .google)
        XCTAssertFalse(editor.areFavoritesVisible)
        XCTAssertTrue(editor.areSuggestionsVisible)
    }

    func testClearWhileEditingBothPlacements() {
        let editor = makeEditor(placement: .compact)
        XCTAssertTrue(editor.isClearWhileEditing)
        editor.applyPlacement(for: .regular)
        XCTAssertTrue(editor.isClearWhileEditing)
        editor.applyPlacement(for: .compact)
        XCTAssertTrue(editor.isClearWhileEditing)
    }

    func testNoMicAffordanceEitherPlacement() {
        for placement: ChromePlacement in [.compact, .regular] {
            let editor = makeEditor(placement: placement)
            XCTAssertFalse(hasMicAffordance(in: editor))
        }
    }

    func testRegularBeginEditingKeepsWebPageAndTopBarButtonsAsIs() throws {
        let fixture = try makeRegularRootWithLoadedTab()
        let root = fixture.root
        let tabID = fixture.tabID

        root.beginEditing()
        root.view.layoutIfNeeded()

        XCTAssertTrue(root.isEditingAddress)
        // Regular address editing never swaps the live webpage out for StartPageView.
        XCTAssertFalse(root.forcedStartPageTabs.contains(tabID))
        XCTAssertFalse(root.editorView.isHidden)
        XCTAssertTrue(root.pillView.isHidden)
        XCTAssertFalse(root.topBarView.isHidden)
        XCTAssertFalse(root.topBarView.leadingStack.isHidden)
        XCTAssertFalse(root.topBarView.trailingStack.isHidden)
        // Each cluster hosts native glass buttons.
        XCTAssertEqual(root.topBarView.leadingButtons.count, 2)
        XCTAssertEqual(root.topBarView.trailingButtons.count, 2)
        let barLabels = (root.topBarView.leadingButtons + root.topBarView.trailingButtons)
            .compactMap(\.accessibilityLabel)
        XCTAssertFalse(barLabels.contains("Done"))

        // Floating editor popover sits above TopBarView in z-order.
        let topBarIndex = try XCTUnwrap(root.view.subviews.firstIndex(of: root.topBarView))
        let editorIndex = try XCTUnwrap(root.view.subviews.firstIndex(of: root.editorView))
        XCTAssertGreaterThan(editorIndex, topBarIndex)

        // Tapping outside the popover closes editing and restores the address pill.
        root.editorView.performOutsideTap()
        root.view.layoutIfNeeded()
        XCTAssertFalse(root.isEditingAddress)
        XCTAssertTrue(root.editorView.isHidden)
        XCTAssertFalse(root.pillView.isHidden)
    }

    func testSelectingFavoriteInRegularPopoverLoadsPageAndEndsEditing() throws {
        let fixture = try makeRegularRootWithLoadedTab()
        let root = fixture.root
        let targetURL = try XCTUnwrap(URL(string: "https://example.org"))

        root.beginEditing()
        XCTAssertTrue(root.isEditingAddress)

        root.editorView.onSelectFavorite?(targetURL)
        XCTAssertFalse(root.isEditingAddress)
        XCTAssertTrue(root.editorView.isHidden)
    }

    func testCompactNonDuoEditingShowsInlineDoneAboveKeyboard() {
        let editor = makeEditor(placement: .compact)
        editor.isNonDuoPhone = true
        editor.isEditing = true
        editor.layoutIfNeeded()

        XCTAssertTrue(editor.isDismissVisible)
        XCTAssertEqual(AddressEditorView.fieldHeight, 44)
        XCTAssertEqual(AddressEditorView.dismissDiameter, 44)
        guard let dismiss = findDismissButton(in: editor) else {
            XCTFail("Expected inline dismiss control")
            return
        }
        // Inline control uses system glass, never a custom filled circle.
        XCTAssertEqual(dismiss.accessibilityLabel, "Dismiss")
        XCTAssertNotNil(dismiss.configuration)
        XCTAssertEqual(dismiss.bounds.width, AddressEditorView.dismissDiameter, accuracy: 0.5)
        XCTAssertEqual(dismiss.bounds.height, AddressEditorView.dismissDiameter, accuracy: 0.5)
        let frameInEditor = dismiss.convert(dismiss.bounds, to: editor)
        let keyboardTop = editor.keyboardLayoutGuide.layoutFrame.minY
        XCTAssertLessThanOrEqual(frameInEditor.maxY, keyboardTop)
        XCTAssertEqual(editor.bounds.width - frameInEditor.maxX, 16, accuracy: 1.0)
    }

    func testCompactInlineDoneHiddenOutsideEditing() {
        let idle = makeEditor(placement: .compact)
        idle.isNonDuoPhone = true
        idle.isEditing = false
        idle.layoutIfNeeded()
        XCTAssertFalse(idle.isDismissVisible)

        let duoIdle = makeEditor(placement: .compact)
        duoIdle.isNonDuoPhone = false
        duoIdle.isEditing = false
        duoIdle.layoutIfNeeded()
        XCTAssertFalse(duoIdle.isDismissVisible)

        let duoEditing = makeEditor(placement: .compact)
        duoEditing.isNonDuoPhone = false
        duoEditing.isEditing = true
        duoEditing.layoutIfNeeded()
        XCTAssertTrue(duoEditing.isDismissVisible)

        let regularEditing = makeEditor(placement: .regular)
        regularEditing.isNonDuoPhone = true
        regularEditing.isEditing = true
        regularEditing.layoutIfNeeded()
        XCTAssertFalse(regularEditing.isDismissVisible)
        XCTAssertTrue(regularEditing.isOutsideDismissEnabled)
    }

    func testMode3EditingHidesBottomStacksAndDismissRestoresBrowsing() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        let phoneFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        TestWindow.attach(root, frame: phoneFrame)
        root.traitOverrides.horizontalSizeClass = .compact
        root.view.layoutIfNeeded()
        root.applyChromePlacement(for: .compact)
        root.updateRailItems()
        root.view.layoutIfNeeded()

        XCTAssertEqual(root.interfaceMode, .nonDuoPhone)
        XCTAssertFalse(root.bottomLeadingStack.isHidden)
        XCTAssertFalse(root.bottomTrailingStack.isHidden)

        root.beginEditing()
        root.view.layoutIfNeeded()

        XCTAssertTrue(root.isEditingAddress)
        XCTAssertTrue(root.editorView.isDismissVisible)
        XCTAssertTrue(root.bottomLeadingStack.isHidden)
        XCTAssertTrue(root.bottomTrailingStack.isHidden)
        XCTAssertTrue(root.bottomLeadingStack.arrangedSubviews.isEmpty)
        XCTAssertTrue(root.bottomTrailingStack.arrangedSubviews.isEmpty)

        root.editorView.performDone()
        root.view.layoutIfNeeded()

        XCTAssertFalse(root.isEditingAddress)
        XCTAssertFalse(root.editorView.isDismissVisible)
        XCTAssertFalse(root.bottomLeadingStack.isHidden)
        XCTAssertFalse(root.bottomTrailingStack.isHidden)
        let leading = root.bottomLeadingStack.arrangedSubviews.compactMap(\.accessibilityLabel)
        let trailing = root.bottomTrailingStack.arrangedSubviews.compactMap(\.accessibilityLabel)
        XCTAssertEqual(leading, ["Back"])
        XCTAssertEqual(trailing, ["Tabs"])
    }

    func testMode3EditingAddressBarTappableAfterKeyboardDismiss() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        let phoneFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        TestWindow.attach(root, frame: phoneFrame)
        root.traitOverrides.horizontalSizeClass = .compact
        root.view.layoutIfNeeded()
        root.applyChromePlacement(for: .compact)
        root.updateRailItems()
        root.view.layoutIfNeeded()

        root.beginEditing()
        root.view.layoutIfNeeded()

        XCTAssertTrue(root.isEditingAddress)
        XCTAssertFalse(root.editorView.isHidden)

        // Resign keyboard
        root.editorView.resignFirstResponder()
        root.view.layoutIfNeeded()

        // Address bar should be docked at the bottom with 44 pt height
        let tapPoint = CGPoint(x: 200, y: 810)
        let hitView = root.view.hitTest(tapPoint, with: nil)
        XCTAssertNotNil(hitView)
        XCTAssertTrue(hitView is UITextField || hitView?.superview is UITextField || hitView?.accessibilityLabel == "Address or search query")
    }

    private func findDismissButton(in view: UIView) -> UIButton? {
        if let button = view as? UIButton, button.accessibilityLabel == "Dismiss" {
            return button
        }
        for subview in view.subviews {
            if let found = findDismissButton(in: subview) {
                return found
            }
        }
        return nil
    }

    private func hasMicAffordance(in view: UIView) -> Bool {
        if let button = view as? UIButton, let label = button.accessibilityLabel?.lowercased(),
           label.contains("mic") || label.contains("dictation") || label.contains("microphone")
        {
            return true
        }
        for subview in view.subviews where hasMicAffordance(in: subview) {
            return true
        }
        return false
    }

    func testAddressBarTapAfterKeyboardDismiss() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        let phoneFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        TestWindow.attach(root, frame: phoneFrame)
        root.traitOverrides.horizontalSizeClass = .compact
        root.view.layoutIfNeeded()
        root.applyChromePlacement(for: .compact)
        root.updateRailItems()
        root.view.layoutIfNeeded()

        root.beginEditing()
        root.view.layoutIfNeeded()

        // Now simulate keyboard dismissal by resigning first responder
        root.editorView.resignFirstResponder()
        root.view.layoutIfNeeded()

        let tapPoint = CGPoint(x: 200, y: 800)
        let hitView = root.view.hitTest(tapPoint, with: nil)
        XCTAssertNotNil(hitView)
        XCTAssertTrue(hitView is UITextField || hitView?.superview is UITextField || hitView?.accessibilityLabel == "Address or search query")
    }

    func testMode3BrowsingAddressBarAndButtonsReceiveTouches() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        let phoneFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        TestWindow.attach(root, frame: phoneFrame)
        root.traitOverrides.horizontalSizeClass = .compact
        root.view.layoutIfNeeded()
        root.applyChromePlacement(for: .compact)
        root.updateRailItems()
        root.view.layoutIfNeeded()

        let url = try XCTUnwrap(URL(string: "https://www.apple.com"))
        let record = TabRecord(url: url, title: "Apple", isPrivate: false)
        root.tabs = [record]
        root.tabPool.create(record)
        root.selectTab(id: record.id)
        root.view.layoutIfNeeded()

        XCTAssertFalse(root.isEditingAddress)
        XCTAssertTrue(root.editorView.isHidden)

        // Pill must receive touches (not editor textField)
        let pillCenter = root.pillView.convert(
            CGPoint(x: root.pillView.bounds.midX, y: root.pillView.bounds.midY),
            to: root.view
        )
        let hitPill = root.view.hitTest(pillCenter, with: nil)
        XCTAssertNotNil(hitPill)
        XCTAssertFalse(hitPill is UITextField)
        XCTAssertTrue(hitPill === root.pillView || hitPill?.isDescendant(of: root.pillView) == true)

        // Bottom leading stack (Back button) must receive touches
        let leadCenter = root.bottomLeadingStack.convert(
            CGPoint(x: root.bottomLeadingStack.bounds.midX, y: root.bottomLeadingStack.bounds.midY),
            to: root.view
        )
        let hitLead = root.view.hitTest(leadCenter, with: nil)
        XCTAssertNotNil(hitLead)
        XCTAssertFalse(hitLead is UITextField)
        XCTAssertTrue(hitLead?.isDescendant(of: root.bottomLeadingStack) == true)

        // Bottom trailing stack (Tabs) must receive touches
        let trailCenter = root.bottomTrailingStack.convert(
            CGPoint(x: root.bottomTrailingStack.bounds.midX, y: root.bottomTrailingStack.bounds.midY),
            to: root.view
        )
        let hitTrail = root.view.hitTest(trailCenter, with: nil)
        XCTAssertNotNil(hitTrail)
        XCTAssertFalse(hitTrail is UITextField)
        XCTAssertTrue(hitTrail?.isDescendant(of: root.bottomTrailingStack) == true)
    }

    func testMode3ScrollMinifiesPillAndHidesBottomButtons() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        let phoneFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        TestWindow.attach(root, frame: phoneFrame)
        root.traitOverrides.horizontalSizeClass = .compact
        root.view.layoutIfNeeded()
        root.applyChromePlacement(for: .compact)
        root.updateRailItems()
        root.view.layoutIfNeeded()

        let url = try XCTUnwrap(URL(string: "https://www.apple.com"))
        let record = TabRecord(url: url, title: "Apple", isPrivate: false)
        root.tabs = [record]
        root.tabPool.create(record)
        root.selectTab(id: record.id)
        root.view.layoutIfNeeded()

        // Initially expanded
        XCTAssertEqual(root.chromeController.state.pill, .expanded)
        XCTAssertFalse(root.bottomLeadingStack.isHidden)
        XCTAssertFalse(root.bottomTrailingStack.isHidden)
        XCTAssertEqual(root.bottomLeadingStack.alpha, 1.0)
        XCTAssertEqual(root.bottomTrailingStack.alpha, 1.0)

        // Scroll down to minify
        let minified = root.chromeController.handle(.scroll(offsetDelta: 30))
        root.applyCommands(minified, animated: false)
        root.view.layoutIfNeeded()

        XCTAssertEqual(root.chromeController.state.pill, .minified)
        XCTAssertTrue(root.bottomLeadingStack.isHidden)
        XCTAssertTrue(root.bottomTrailingStack.isHidden)
        XCTAssertEqual(root.bottomLeadingStack.alpha, 0.0)
        XCTAssertEqual(root.bottomTrailingStack.alpha, 0.0)

        // Scroll up to restore (revealThreshold is 32)
        let expanded = root.chromeController.handle(.scroll(offsetDelta: -40))
        root.applyCommands(expanded, animated: false)
        root.view.layoutIfNeeded()

        XCTAssertEqual(root.chromeController.state.pill, .expanded)
        XCTAssertFalse(root.bottomLeadingStack.isHidden)
        XCTAssertFalse(root.bottomTrailingStack.isHidden)
        XCTAssertEqual(root.bottomLeadingStack.alpha, 1.0)
        XCTAssertEqual(root.bottomTrailingStack.alpha, 1.0)
    }

    func testMode3PillTapOpensLibraryViewToStartPage() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        let phoneFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        TestWindow.attach(root, frame: phoneFrame)
        root.traitOverrides.horizontalSizeClass = .compact
        root.view.layoutIfNeeded()

        let url = try XCTUnwrap(URL(string: "https://www.apple.com"))
        let record = TabRecord(url: url, title: "Apple", isPrivate: false)
        root.tabs = [record]
        root.tabPool.create(record)
        root.selectTab(id: record.id)
        root.view.layoutIfNeeded()

        XCTAssertFalse(root.isLibraryVisible)

        // Pill tap in Mode 3 routes to openBookmarksLibrary(tab: .startPage)
        root.handlePillTap()
        root.view.layoutIfNeeded()

        XCTAssertTrue(root.isLibraryVisible)
        XCTAssertEqual(root.bookmarksLibraryView.currentTab, .startPage)
    }

    func testTextFieldShouldClearResetsTextAndNotifies() {
        let editor = makeEditor(placement: .compact)
        editor.configure(text: "https://apple.com", suggestions: [], engine: .google)
        editor.isEditing = true
        var changedText: String?
        editor.onTextChanged = { text in
            changedText = text
        }

        let textField = editor.textFieldForTesting
        let shouldClear = editor.textFieldShouldClear(textField)
        XCTAssertTrue(shouldClear)
        XCTAssertEqual(textField.text, "")
        XCTAssertEqual(changedText, "")
        XCTAssertFalse(editor.isTypingModeForTesting)
    }

    func testMode3DismissButtonClosesLibraryView() throws {
        let database = try OuterViewDatabase(inMemory: true)
        let root = BrowserRootViewController(database: database)
        let phoneFrame = CGRect(x: 0, y: 0, width: 402, height: 874)
        TestWindow.attach(root, frame: phoneFrame)
        root.traitOverrides.horizontalSizeClass = .compact
        root.view.layoutIfNeeded()

        root.openBookmarksLibrary(tab: .startPage)
        root.beginEditing()
        root.view.layoutIfNeeded()

        XCTAssertTrue(root.isLibraryVisible)
        XCTAssertTrue(root.isEditingAddress)

        // Tapping the big X dismiss button triggers dismissStartPageOrEditing()
        root.dismissStartPageOrEditing()
        root.view.layoutIfNeeded()

        XCTAssertFalse(root.isEditingAddress)
        XCTAssertFalse(root.isLibraryVisible)
    }
}
