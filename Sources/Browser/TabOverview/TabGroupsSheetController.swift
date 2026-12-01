// TabOverview — Modal sheet for switching, creating, renaming, reordering, and deleting Tab Groups.

import UIKit

/// Snapshot of the tab-group state rendered by the management sheet and bottom picker.
struct TabGroupsSheetState: Equatable, Sendable {
    let isPrivate: Bool
    let selectedGroupID: UUID?
    let standardCount: Int
    let privateCount: Int
    let groups: [GroupCapsuleItem]
}

/// Value-1 cell rendering title plus right-aligned tab count.
@MainActor
final class TabGroupsSheetRowCell: UITableViewCell {
    static let reuseIdentifier = "TabGroupsSheetRowCell"

    override init(style _: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .value1, reuseIdentifier: reuseIdentifier)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Safari-style sheet listing Standard tabs, Private, named Tab Groups, and group creation actions.
/// Selection and creation dismiss the entire sheet stack; rename, reorder, and delete stay open and reload.
@MainActor
final class TabGroupsSheetController: UIViewController {
    enum Action {
        case selectStandardAll
        case selectPrivate
        case selectGroup(UUID)
        case createGroup(name: String, withAllStandardTabs: Bool)
        case renameGroup(UUID, name: String)
        case deleteGroup(UUID)
        case reorderGroups([UUID])
        case copyGroupLinks(UUID)
        case bookmarkGroup(UUID)
    }

    enum Row: Equatable {
        case allSelected(active: Bool)
        case privateRow(active: Bool)
        case group(UUID, String, Int, active: Bool)
        case createEmpty
        case createWithTabs(count: Int)
    }

    enum Segment: Equatable {
        case all(active: Bool)
        case `private`(active: Bool)
        case group(UUID, String, active: Bool)

        nonisolated init?(row: Row) {
            switch row {
            case let .allSelected(active):
                self = .all(active: active)
            case let .privateRow(active):
                self = .private(active: active)
            case let .group(id, name, _, active):
                self = .group(id, name, active: active)
            case .createEmpty, .createWithTabs:
                return nil
            }
        }
    }

    nonisolated static let headerTitle = "Tab Groups"
    nonisolated static let headerHeight: CGFloat = 52
    nonisolated static let closeButtonDiameter: CGFloat = 36

    var onAction: (@MainActor (Action) -> Void)?

    private let stateProvider: @MainActor () -> TabGroupsSheetState
    private var currentState = TabGroupsSheetState(
        isPrivate: false,
        selectedGroupID: nil,
        standardCount: 0,
        privateCount: 0,
        groups: []
    )
    private var currentRows: [Row] = []
    private var currentSegments: [Segment] = []

    private let headerBar = UIView()
    private let editButton = UIButton(type: .system)
    private let headerTitleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let pillControl = UISegmentedControl()
    private var pillHeightConstraint: NSLayoutConstraint?
    private var pillTopConstraint: NSLayoutConstraint?
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    init(stateProvider: @MainActor @escaping () -> TabGroupsSheetState) {
        self.stateProvider = stateProvider
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupHierarchy()
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePillAccessibility()
    }

    // MARK: - Row derivation

    nonisolated static func rows(for state: TabGroupsSheetState) -> [Row] {
        var rows: [Row] = [
            .allSelected(active: !state.isPrivate && state.selectedGroupID == nil),
            .privateRow(active: state.isPrivate)
        ]
        for item in state.groups {
            guard let id = item.id else { continue }
            rows.append(.group(id, item.title, item.count, active: id == state.selectedGroupID))
        }
        rows.append(.createEmpty)
        if state.standardCount > 0 {
            rows.append(.createWithTabs(count: state.standardCount))
        }
        return rows
    }

    nonisolated static func segments(for state: TabGroupsSheetState) -> [Segment] {
        rows(for: state).compactMap { Segment(row: $0) }
    }

    func reload() {
        currentState = stateProvider()
        currentRows = Self.rows(for: currentState)
        currentSegments = Self.segments(for: currentState)
        pillControl.removeAllSegments()
        for (index, segment) in currentSegments.enumerated() {
            switch segment {
            case .all:
                pillControl.insertSegment(withTitle: "All", at: index, animated: false)
            case .private:
                pillControl.insertSegment(withTitle: "Private", at: index, animated: false)
            case let .group(_, name, _):
                pillControl.insertSegment(withTitle: name, at: index, animated: false)
            }
        }
        let activeIndex = currentSegments.firstIndex {
            switch $0 {
            case let .all(active), let .private(active):
                active
            case let .group(_, _, active):
                active
            }
        }
        pillControl.selectedSegmentIndex = activeIndex ?? UISegmentedControl.noSegment

        // Hide the fixed segmented control once many groups exist so labels never crush.
        let showCompactPill = currentSegments.count <= 4
        pillControl.isHidden = !showCompactPill
        pillHeightConstraint?.constant = showCompactPill ? 32 : 0
        pillTopConstraint?.constant = showCompactPill ? 8 : 0

        let groupRowCount = currentRows.reduce(0) { partial, row in
            if case .group = row {
                return partial + 1
            }
            return partial
        }
        if groupRowCount < 2, tableView.isEditing {
            tableView.setEditing(false, animated: false)
        }
        editButton.isHidden = groupRowCount < 2
        updateEditButtonTitle()

        updatePillAccessibility()
        tableView.reloadData()
    }

    func segmentAccessibilityLabel(at index: Int) -> String? {
        guard index >= 0, index < currentSegments.count else { return nil }
        switch currentSegments[index] {
        case .all:
            return "All"
        case .private:
            return "Private"
        case let .group(_, name, _):
            return name
        }
    }

    private func updatePillAccessibility() {
        let labels = currentSegments.indices.map { segmentAccessibilityLabel(at: $0) ?? "" }
        let identifiers = labels.map { "TabGroupsSheet.Pill.\($0)" }
        SegmentedAccessibility.update(pillControl, labels: labels, identifiers: identifiers)
    }

    private func handlePillChanged() {
        guard pillControl.selectedSegmentIndex >= 0,
              pillControl.selectedSegmentIndex < currentSegments.count
        else { return }
        switch currentSegments[pillControl.selectedSegmentIndex] {
        case .all:
            forwardAndDismiss(.selectStandardAll)
        case .private:
            forwardAndDismiss(.selectPrivate)
        case let .group(id, _, _):
            forwardAndDismiss(.selectGroup(id))
        }
    }

    private func handleEditTapped() {
        tableView.setEditing(!tableView.isEditing, animated: true)
        updateEditButtonTitle()
    }

    private func updateEditButtonTitle() {
        let title = tableView.isEditing ? "Done" : "Edit"
        editButton.setTitle(title, for: .normal)
        editButton.titleLabel?.font = .systemFont(ofSize: 16, weight: tableView.isEditing ? .semibold : .regular)
    }

    // MARK: - Row presentation

    private func title(for row: Row) -> String {
        switch row {
        case .allSelected:
            return TabOverviewViewController.tabsCapsuleCountTitle(count: currentState.standardCount)
        case .privateRow:
            return "Private"
        case let .group(_, name, _, _):
            return name
        case .createEmpty:
            return "New Empty Tab Group"
        case let .createWithTabs(count):
            let ending = TabOverviewViewController.tabsCapsuleCountTitle(count: count)
            return "New Tab Group with \(ending)"
        }
    }

    private func detail(for row: Row) -> String? {
        switch row {
        case .allSelected:
            "Start Page"
        case .privateRow:
            currentState.privateCount > 0
                ? TabOverviewViewController.tabsCapsuleCountTitle(count: currentState.privateCount)
                : nil
        case let .group(_, _, count, _):
            TabOverviewViewController.tabsCapsuleCountTitle(count: count)
        case .createEmpty, .createWithTabs:
            nil
        }
    }

    private nonisolated static func systemImageName(for row: Row) -> String {
        switch row {
        case .allSelected: "square.on.square"
        case .privateRow: "hand.raised"
        case .group: "folder"
        case .createEmpty, .createWithTabs: "plus.square.on.square"
        }
    }

    private nonisolated static func isActive(_ row: Row) -> Bool {
        switch row {
        case let .allSelected(active), let .privateRow(active):
            active
        case let .group(_, _, _, active):
            active
        case .createEmpty, .createWithTabs:
            false
        }
    }

    // MARK: - Forwarding

    private func forwardAndDismiss(_ action: Action) {
        onAction?(action)
        reload()
        dismissSheet()
    }

    private func forwardKeepingSheetOpen(_ action: Action) {
        onAction?(action)
        reload()
    }

    /// Dismisses via `presentingViewController` so calling from a `UIAlertAction`
    /// tears down the sheet itself rather than targeting the dismissing alert child.
    private func dismissSheet() {
        if let presenter = presentingViewController {
            presenter.dismiss(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    private func handleCloseTapped() {
        dismissSheet()
    }

    // MARK: - Prompts

    private func promptCreateGroup(withAllStandardTabs: Bool) {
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
            self.forwardAndDismiss(.createGroup(name: name, withAllStandardTabs: withAllStandardTabs))
        })
        present(alert, animated: true)
    }

    private func promptRenameGroup(id: UUID, name: String) {
        let alert = UIAlertController(title: "Rename Tab Group", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = name
            field.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let raw = alert?.textFields?.first?.text,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return }
            let updated = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            self.forwardKeepingSheetOpen(.renameGroup(id, name: updated))
        })
        present(alert, animated: true)
    }

    private func confirmDeleteGroup(id: UUID, name: String, count: Int) {
        let countLabel = TabOverviewViewController.tabsCapsuleCountTitle(count: count).lowercased()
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
            self.forwardKeepingSheetOpen(.deleteGroup(id))
        })
        present(alert, animated: true)
    }

    // MARK: - Layout

    private func setupHierarchy() {
        view.backgroundColor = .systemGroupedBackground

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerBar)

        editButton.accessibilityIdentifier = "TabGroupsSheet.EditButton"
        editButton.setTitle("Edit", for: .normal)
        editButton.isHidden = true
        editButton.translatesAutoresizingMaskIntoConstraints = false
        editButton.addAction(
            UIAction { [weak self] _ in self?.handleEditTapped() },
            for: .touchUpInside
        )
        headerBar.addSubview(editButton)

        headerTitleLabel.text = Self.headerTitle
        headerTitleLabel.font = .preferredFont(forTextStyle: .headline)
        headerTitleLabel.textColor = .label
        headerTitleLabel.adjustsFontForContentSizeCategory = true
        headerTitleLabel.textAlignment = .center
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerTitleLabel)

        closeButton.accessibilityIdentifier = "TabGroupsSheet.CloseButton"
        closeButton.accessibilityLabel = "Done"
        let checkGlyph = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        closeButton.setImage(checkGlyph, for: .normal)
        closeButton.tintColor = .white
        closeButton.backgroundColor = .systemBlue
        closeButton.layer.cornerRadius = Self.closeButtonDiameter / 2
        closeButton.layer.masksToBounds = true
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addAction(
            UIAction { [weak self] _ in self?.handleCloseTapped() },
            for: .touchUpInside
        )
        headerBar.addSubview(closeButton)

        pillControl.translatesAutoresizingMaskIntoConstraints = false
        pillControl.accessibilityIdentifier = "TabGroupsSheet.Pill"
        pillControl.apportionsSegmentWidthsByContent = true
        pillControl.setTitleTextAttributes([.foregroundColor: UIColor.label], for: .selected)
        pillControl.setTitleTextAttributes([.foregroundColor: UIColor.secondaryLabel], for: .normal)
        pillControl.addAction(
            UIAction { [weak self] _ in self?.handlePillChanged() },
            for: .valueChanged
        )
        view.addSubview(pillControl)

        tableView.accessibilityIdentifier = "TabGroupsSheet.Table"
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsSelectionDuringEditing = false
        tableView.register(
            TabGroupsSheetRowCell.self,
            forCellReuseIdentifier: TabGroupsSheetRowCell.reuseIdentifier
        )
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        let pillTop = pillControl.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 8)
        let pillHeight = pillControl.heightAnchor.constraint(equalToConstant: 32)
        pillTopConstraint = pillTop
        pillHeightConstraint = pillHeight

        NSLayoutConstraint.activate([
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            editButton.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 16),
            editButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            headerTitleLabel.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor),
            headerTitleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerTitleLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: editButton.trailingAnchor,
                constant: 12
            ),
            headerTitleLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: closeButton.leadingAnchor,
                constant: -12
            ),

            closeButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -12),
            closeButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: Self.closeButtonDiameter),
            closeButton.heightAnchor.constraint(equalToConstant: Self.closeButtonDiameter),

            pillControl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            pillControl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            pillTop,
            pillHeight,

            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: pillControl.bottomAnchor, constant: 8),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
}

// MARK: - UITableViewDataSource, UITableViewDelegate

extension TabGroupsSheetController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in _: UITableView) -> Int {
        1
    }

    func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        currentRows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: TabGroupsSheetRowCell.reuseIdentifier,
            for: indexPath
        ) as? TabGroupsSheetRowCell
        else {
            return UITableViewCell()
        }
        let row = currentRows[indexPath.row]
        let isCreateRow = switch row {
        case .createEmpty, .createWithTabs: true
        default: false
        }
        cell.imageView?.image = UIImage(systemName: Self.systemImageName(for: row))
        cell.imageView?.tintColor = isCreateRow ? .systemBlue : .label
        cell.textLabel?.text = title(for: row)
        cell.textLabel?.textColor = isCreateRow ? .systemBlue : .label
        cell.detailTextLabel?.text = detail(for: row)
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.accessoryType = Self.isActive(row) ? .checkmark : .none
        cell.showsReorderControl = true
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch currentRows[indexPath.row] {
        case .allSelected:
            forwardAndDismiss(.selectStandardAll)
        case .privateRow:
            forwardAndDismiss(.selectPrivate)
        case let .group(id, _, _, _):
            forwardAndDismiss(.selectGroup(id))
        case .createEmpty:
            promptCreateGroup(withAllStandardTabs: false)
        case .createWithTabs:
            promptCreateGroup(withAllStandardTabs: true)
        }
    }

    func tableView(_: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        if case .group = currentRows[indexPath.row] {
            return true
        }
        return false
    }

    func tableView(
        _: UITableView,
        editingStyleForRowAt indexPath: IndexPath
    ) -> UITableViewCell.EditingStyle {
        if case .group = currentRows[indexPath.row] {
            return .delete
        }
        return .none
    }

    func tableView(
        _: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard editingStyle == .delete,
              case let .group(id, name, count, _) = currentRows[indexPath.row]
        else { return }
        confirmDeleteGroup(id: id, name: name, count: count)
    }

    func tableView(_: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        if case .group = currentRows[indexPath.row] {
            return true
        }
        return false
    }

    func tableView(
        _: UITableView,
        targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
        toProposedIndexPath proposedDestinationIndexPath: IndexPath
    ) -> IndexPath {
        let groupIndices = currentRows.indices.filter {
            if case .group = currentRows[$0] {
                return true
            }
            return false
        }
        guard let firstGroup = groupIndices.first, let lastGroup = groupIndices.last else {
            return sourceIndexPath
        }
        let clamped = min(max(proposedDestinationIndexPath.row, firstGroup), lastGroup)
        return IndexPath(row: clamped, section: 0)
    }

    func tableView(
        _: UITableView,
        moveRowAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        guard sourceIndexPath.row != destinationIndexPath.row,
              currentRows.indices.contains(sourceIndexPath.row),
              currentRows.indices.contains(destinationIndexPath.row)
        else { return }
        let moved = currentRows.remove(at: sourceIndexPath.row)
        currentRows.insert(moved, at: destinationIndexPath.row)
        let orderedIDs: [UUID] = currentRows.compactMap { row in
            if case let .group(id, _, _, _) = row {
                return id
            }
            return nil
        }
        forwardKeepingSheetOpen(.reorderGroups(orderedIDs))
    }

    func tableView(
        _: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard case let .group(id, name, count, _) = currentRows[indexPath.row] else {
            return nil
        }
        let deleteAction = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, completion in
            self?.confirmDeleteGroup(id: id, name: name, count: count)
            completion(true)
        }
        deleteAction.image = UIImage(systemName: "trash")

        let renameAction = UIContextualAction(style: .normal, title: "Rename") { [weak self] _, _, completion in
            self?.promptRenameGroup(id: id, name: name)
            completion(true)
        }
        renameAction.backgroundColor = .systemBlue
        renameAction.image = UIImage(systemName: "pencil")

        let config = UISwipeActionsConfiguration(actions: [deleteAction, renameAction])
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    func tableView(
        _: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point _: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard case let .group(id, name, count, _) = currentRows[indexPath.row] else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return UIMenu() }
            var items: [UIMenuElement] = [
                UIAction(title: "Rename…", image: UIImage(systemName: "pencil")) { _ in
                    self.promptRenameGroup(id: id, name: name)
                }
            ]
            if count > 0 {
                items.append(
                    UIAction(title: "Copy Links", image: UIImage(systemName: "doc.on.doc")) { _ in
                        self.forwardAndDismiss(.copyGroupLinks(id))
                    }
                )
                items.append(
                    UIAction(title: "Bookmark Tab Group…", image: UIImage(systemName: "book")) { _ in
                        self.forwardAndDismiss(.bookmarkGroup(id))
                    }
                )
            }
            items.append(
                UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    self.confirmDeleteGroup(id: id, name: name, count: count)
                }
            )
            return UIMenu(children: items)
        }
    }
}
