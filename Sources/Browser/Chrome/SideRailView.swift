// Chrome — Adaptive command rail hosting system toolbar glass.

import UIKit

/// One rail button model: icon, accessibility label, and tap handler.
struct RailAction {
    let systemImageName: String
    let accessibilityLabel: String
    let isProminent: Bool
    let isEnabled: Bool
    let menu: UIMenu?
    let menuProvider: (@MainActor () -> UIMenu?)?
    let showsMenuAsPrimaryAction: Bool
    let handler: @MainActor () -> Void

    init(
        systemImageName: String,
        accessibilityLabel: String,
        isProminent: Bool = false,
        isEnabled: Bool = true,
        menu: UIMenu? = nil,
        menuProvider: (@MainActor () -> UIMenu?)? = nil,
        showsMenuAsPrimaryAction: Bool = true,
        handler: @MainActor @escaping () -> Void = {}
    ) {
        self.systemImageName = systemImageName
        self.accessibilityLabel = accessibilityLabel
        self.isProminent = isProminent
        self.isEnabled = isEnabled
        self.menu = menu
        self.menuProvider = menuProvider
        self.showsMenuAsPrimaryAction = showsMenuAsPrimaryAction
        self.handler = handler
    }

    static func back(
        isEnabled: Bool = true,
        menuProvider: (@MainActor () -> UIMenu?)? = nil,
        handler: @MainActor @escaping () -> Void
    ) -> RailAction {
        RailAction(
            systemImageName: "chevron.left",
            accessibilityLabel: "Back",
            isEnabled: isEnabled,
            menuProvider: menuProvider,
            showsMenuAsPrimaryAction: false,
            handler: handler
        )
    }

    static func bookmarks(
        menuProvider: (@MainActor () -> UIMenu?)? = nil,
        showsMenuAsPrimaryAction: Bool = false,
        handler: @MainActor @escaping () -> Void
    ) -> RailAction {
        RailAction(
            systemImageName: "book",
            accessibilityLabel: "Bookmarks",
            menuProvider: menuProvider,
            showsMenuAsPrimaryAction: showsMenuAsPrimaryAction,
            handler: handler
        )
    }

    static func newTab(handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(systemImageName: "plus", accessibilityLabel: "New Tab", handler: handler)
    }

    static func tabs(
        menuProvider: (@MainActor () -> UIMenu?)? = nil,
        showsMenuAsPrimaryAction: Bool = false,
        handler: @MainActor @escaping () -> Void
    ) -> RailAction {
        RailAction(
            systemImageName: "square.on.square",
            accessibilityLabel: "Tabs",
            menuProvider: menuProvider,
            showsMenuAsPrimaryAction: showsMenuAsPrimaryAction,
            handler: handler
        )
    }

    static func search(handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(systemImageName: "magnifyingglass", accessibilityLabel: "Search", handler: handler)
    }

    static func overviewMenu(menu: UIMenu) -> RailAction {
        RailAction(
            systemImageName: "ellipsis",
            accessibilityLabel: "Overview Menu",
            menu: menu
        )
    }

    static func done(handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(
            systemImageName: "checkmark",
            accessibilityLabel: "Done",
            isProminent: true,
            handler: handler
        )
    }

    static func cancel(handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(
            systemImageName: "xmark",
            accessibilityLabel: "Cancel",
            isProminent: false,
            handler: handler
        )
    }

    static func addFolder(handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(
            systemImageName: "folder.badge.plus",
            accessibilityLabel: "New Folder",
            handler: handler
        )
    }

    static func edit(isEditing: Bool = false, handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(
            systemImageName: isEditing ? "checkmark" : "pencil",
            accessibilityLabel: isEditing ? "Done Editing" : "Edit Bookmarks",
            handler: handler
        )
    }

    static func files(handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(
            systemImageName: "folder",
            accessibilityLabel: "Files",
            handler: handler
        )
    }

    static func clear(label: String = "Clear History", isEnabled: Bool = true, handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(
            systemImageName: "trash",
            accessibilityLabel: label,
            isEnabled: isEnabled,
            handler: handler
        )
    }

    static func readingListMenu(menu: UIMenu) -> RailAction {
        RailAction(
            systemImageName: "ellipsis",
            accessibilityLabel: "Reading List Options",
            menu: menu
        )
    }

    static func deleteSelected(isEnabled: Bool = true, handler: @MainActor @escaping () -> Void) -> RailAction {
        RailAction(
            systemImageName: "trash",
            accessibilityLabel: "Delete Selected",
            isEnabled: isEnabled,
            handler: handler
        )
    }
}

/// Vertical rail overlay pinned full-bleed so safe area matches the window.
/// Stacks render as a column aligned with the hardware Control Center icon.
/// Only stacks hit-test so web content stays tappable elsewhere.
@MainActor
final class SideRailView: UIView {
    nonisolated static let buttonCenterFromTrailingEdge: CGFloat = 47
    nonisolated static let spacing: CGFloat = 8
    nonisolated static let columnWidth: CGFloat = 44
    nonisolated static let safeColumnWidth: CGFloat = 84
    nonisolated static let topPadding: CGFloat = 12
    nonisolated static let bottomPadding: CGFloat = 4
    nonisolated static let reservedOcclusionHeight: CGFloat = 174
    /// Bottom-bar metrics are owned by the mapper; this view only forwards
    /// so rail and bottom hosts can never drift apart.
    nonisolated static var bottomBarHeight: CGFloat {
        SystemToolbarMapper.bottomBarHeight
    }

    nonisolated static var bottomBarCornerRadius: CGFloat {
        SystemToolbarMapper.bottomBarCornerRadius
    }

    nonisolated static var bottomBarSymbolPointSize: CGFloat {
        SystemToolbarMapper.bottomBarSymbolPointSize
    }

    nonisolated static var bottomBarSpacing: CGFloat {
        SystemToolbarMapper.bottomBarSpacing
    }

    /// Width of the system column the rail lives in: the live right inset
    /// when the system reports one, otherwise the measured Duo column.
    nonisolated static func systemColumnWidth(safeAreaRight: CGFloat) -> CGFloat {
        safeAreaRight > 0 ? safeAreaRight : safeColumnWidth
    }

    /// Landscape with a larger bottom inset means the hinge sits at the bottom,
    /// so the camera cutout hangs off the bottom edge instead of the top.
    nonisolated static func isCameraAtBottom(bounds: CGRect, safeAreaTop: CGFloat, safeAreaBottom: CGFloat) -> Bool {
        bounds.width > bounds.height && safeAreaBottom > safeAreaTop
    }

    /// Trailing clearance never drops below the measured Duo column,
    /// keeping the pill clear of the status cluster when no inset is vended.
    nonisolated static func effectiveTrailingColumn(safeAreaRight: CGFloat) -> CGFloat {
        max(safeAreaRight, safeColumnWidth)
    }

    /// Top reserve below the status/camera region; bottom-hinge landscape
    /// skips the height floor since the camera sits on the bottom edge.
    nonisolated static func topReserve(safeAreaTop: CGFloat, reservedMaxY: CGFloat, isCameraAtBottom: Bool) -> CGFloat {
        if isCameraAtBottom {
            return safeAreaTop + topPadding
        }
        return max(safeAreaTop, reservedMaxY, reservedOcclusionHeight) + topPadding
    }

    /// Bottom reserve above the home indicator; bottom-hinge landscape
    /// keeps a full column so buttons clear the camera housing.
    nonisolated static func bottomReserve(safeAreaBottom: CGFloat, isCameraAtBottom: Bool) -> CGFloat {
        if isCameraAtBottom {
            return max(safeAreaBottom, safeColumnWidth) + bottomPadding
        }
        return safeAreaBottom + bottomPadding
    }

    /// Top of the column: below both the safe area and any camera occlusion.
    /// The outer display reports zero top safe area, so the height floor keeps
    /// chrome below the status/camera region even when no occlusion is vended.
    nonisolated static func topOffset(safeAreaTop: CGFloat, reservedMaxY: CGFloat) -> CGFloat {
        topReserve(safeAreaTop: safeAreaTop, reservedMaxY: reservedMaxY, isCameraAtBottom: false)
    }

    /// X origin of the rail column so button centers align with the Control Center icon.
    nonisolated static func columnOriginX(boundsMaxX: CGFloat, safeAreaRight _: CGFloat = 0) -> CGFloat {
        boundsMaxX - buttonCenterFromTrailingEdge - columnWidth / 2
    }

    /// Y of the suffix group bottom edge.
    nonisolated static func suffixBottomY(boundsMaxY: CGFloat, safeAreaBottom: CGFloat) -> CGFloat {
        suffixBottomY(boundsMaxY: boundsMaxY, safeAreaBottom: safeAreaBottom, isCameraAtBottom: false)
    }

    /// Bottom edge accounting for bottom-hinge landscape where the camera
    /// housing needs a full column of clearance.
    nonisolated static func suffixBottomY(boundsMaxY: CGFloat, safeAreaBottom: CGFloat, isCameraAtBottom: Bool) -> CGFloat {
        boundsMaxY - bottomReserve(safeAreaBottom: safeAreaBottom, isCameraAtBottom: isCameraAtBottom)
    }

    /// Full column frame inside `bounds`, centered under the Control Center icon.
    nonisolated static func columnFrame(
        bounds: CGRect,
        safeAreaTop: CGFloat,
        reservedMaxY: CGFloat,
        safeAreaBottom: CGFloat,
        safeAreaRight: CGFloat = 0,
        isCameraAtBottom: Bool = false
    ) -> CGRect {
        let top = topReserve(safeAreaTop: safeAreaTop, reservedMaxY: reservedMaxY, isCameraAtBottom: isCameraAtBottom)
        let bottom = suffixBottomY(boundsMaxY: bounds.maxY, safeAreaBottom: safeAreaBottom, isCameraAtBottom: isCameraAtBottom)
        return CGRect(
            x: columnOriginX(boundsMaxX: bounds.maxX, safeAreaRight: safeAreaRight),
            y: top,
            width: columnWidth,
            height: max(0, bottom - top)
        )
    }

    /// Camera/system occlusion union whose maxY pushes the column down. Read
    /// live in `layoutSubviews` together with the safe area.
    var reservedOcclusionUnion: CGRect = .zero

    /// Last rail state actually applied through `setRailState`. A repeat
    /// request for the same rail skips the spring so buttons never restart.
    private(set) var lastAppliedRail: RailState?

    /// Number of times the appear/disappear spring body actually ran.
    private(set) var applyCount: Int = 0

    private let topStack = UIStackView()
    private let bottomStack = UIStackView()

    var buttons: [UIButton] {
        (topStack.arrangedSubviews + bottomStack.arrangedSubviews).compactMap { $0 as? UIButton }
    }

    func button(labeled label: String) -> UIButton? {
        buttons.first { $0.accessibilityLabel == label }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    nonisolated static func expectedStackHeight(itemCount: Int) -> CGFloat {
        guard itemCount > 0 else { return 0 }
        return CGFloat(itemCount) * SystemToolbarMapper.hitTarget + CGFloat(itemCount - 1) * spacing
    }

    private func updateStack(_ stack: UIStackView, with items: [RailAction]) {
        // Clear old buttons before resizing so shrink and grow transitions both match
        // expectedStackHeight before populateStack calls layoutIfNeeded().
        SystemToolbarMapper.clearStack(stack)
        stack.bounds.size = CGSize(
            width: Self.columnWidth,
            height: Self.expectedStackHeight(itemCount: items.count)
        )
        SystemToolbarMapper.populateStack(stack, with: items, axis: .vertical, spacing: Self.spacing)
    }

    func setItems(prefix: [RailAction], suffix: [RailAction]) {
        updateStack(topStack, with: prefix)
        updateStack(bottomStack, with: suffix)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let cameraAtBottom = Self.isCameraAtBottom(
            bounds: bounds,
            safeAreaTop: safeAreaInsets.top,
            safeAreaBottom: safeAreaInsets.bottom
        )
        let top = Self.topReserve(
            safeAreaTop: safeAreaInsets.top,
            reservedMaxY: reservedOcclusionUnion.maxY,
            isCameraAtBottom: cameraAtBottom
        )
        let bottom = Self.suffixBottomY(
            boundsMaxY: bounds.maxY,
            safeAreaBottom: safeAreaInsets.bottom,
            isCameraAtBottom: cameraAtBottom
        )
        let originX = Self.columnOriginX(boundsMaxX: bounds.maxX, safeAreaRight: safeAreaInsets.right)
        let width = Self.columnWidth
        let targetSize = CGSize(width: width, height: UIView.noIntrinsicMetric)
        let topHeight = topStack.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: .defaultHigh,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        topStack.frame = CGRect(x: originX, y: top, width: width, height: topHeight)
        let bottomHeight = bottomStack.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: .defaultHigh,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        bottomStack.frame = CGRect(x: originX, y: bottom - bottomHeight, width: width, height: bottomHeight)
    }

    override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
        if topStack.alpha > 0.1, topStack.frame.contains(point) {
            return true
        }
        if bottomStack.alpha > 0.1, bottomStack.frame.contains(point) {
            return true
        }
        return false
    }

    func setRailState(_ rail: RailState, pill _: PillState, animated: Bool) {
        // Rapid toggles restart from current presentation; completion converges to final model state.
        guard rail != lastAppliedRail else { return }
        let update = { [weak self] in
            guard let self else { return }
            let showStacks = (rail == .visible)

            self.topStack.alpha = showStacks ? 1 : 0
            self.topStack.transform = showStacks ? .identity : CGAffineTransform(translationX: 30, y: 0)
            self.topStack.accessibilityElementsHidden = !showStacks

            self.bottomStack.alpha = showStacks ? 1 : 0
            self.bottomStack.transform = showStacks ? .identity : CGAffineTransform(translationX: 30, y: 0)
            self.bottomStack.accessibilityElementsHidden = !showStacks
        }
        if animated {
            UIView.animate(
                withDuration: BrowserRootViewController.railHideDuration,
                delay: 0,
                usingSpringWithDamping: 0.85,
                initialSpringVelocity: 0.5,
                options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState],
                animations: update,
                completion: { [weak self] _ in
                    guard let self else { return }
                    let show = (self.lastAppliedRail == .visible)
                    self.topStack.alpha = show ? 1 : 0
                    self.bottomStack.alpha = show ? 1 : 0
                    self.topStack.transform = show ? .identity : CGAffineTransform(translationX: 30, y: 0)
                    self.bottomStack.transform = show ? .identity : CGAffineTransform(translationX: 30, y: 0)
                }
            )
        } else {
            update()
        }
        lastAppliedRail = rail
        applyCount += 1
    }

    // MARK: - Private

    private func setup() {
        backgroundColor = .clear
        isOpaque = false
        for stack in [topStack, bottomStack] {
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = Self.spacing
            addSubview(stack)
        }
    }
}
