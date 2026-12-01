// TabOverview — Scrollable, auto-expanding Liquid Glass capsule for mode and tab group switching.

import UIKit

/// Live scrub or tap target derived from privacy mode and group identity.
enum PickerSelection: Equatable, Sendable {
    case allStandard
    case `private`
    case group(UUID)
}

/// Safari-faithful bottom capsule hosting Private, Standard count, and named Tab Groups.
/// Expands smoothly up to available width, scrolls horizontally on overflow, and supports scrubbing and drop targets.
@MainActor
final class TabGroupPickerBar: UIView, UIGestureRecognizerDelegate, UIDropInteractionDelegate {
    nonisolated static let barHeight: CGFloat = 44
    nonisolated static let minBarWidth: CGFloat = 160
    nonisolated static let minSegmentWidth: CGFloat = 56
    nonisolated static let maxSegmentWidth: CGFloat = 180
    nonisolated static let segmentSpacing: CGFloat = 2
    nonisolated static let horizontalPadding: CGFloat = 4

    var onTap: (@MainActor () -> Void)?
    var onScrubSelect: (@MainActor (PickerSelection) -> Void)?
    var onScrubEnd: (@MainActor (PickerSelection) -> Void)?
    var groupMenuProvider: (@MainActor (UUID) -> UIMenu?)?
    var onDropTabIDs: (@MainActor ([UUID], PickerSelection) -> Void)?

    // MARK: - Pure Derivation Helpers

    nonisolated static func selection(
        isPrivate: Bool,
        selectedGroupID: UUID?,
        groups: [GroupCapsuleItem]
    ) -> PickerSelection {
        if isPrivate {
            return .private
        }
        if let selectedGroupID, groups.contains(where: { $0.id == selectedGroupID }) {
            return .group(selectedGroupID)
        }
        return .allStandard
    }

    nonisolated static func compactSegments(for state: TabGroupsSheetState) -> (modeTitle: String, countTitle: String) {
        let mode: TabOverviewMode = state.isPrivate ? .privateMode : .standard
        let count = state.isPrivate ? state.privateCount : state.standardCount
        return (
            TabOverviewViewController.otherModeTitle(for: mode),
            TabOverviewViewController.tabsCapsuleCountTitle(count: count)
        )
    }

    nonisolated static func compactTitle(for state: TabGroupsSheetState) -> String {
        let segments = compactSegments(for: state)
        return "\(segments.modeTitle) · \(segments.countTitle)"
    }

    // MARK: - Subviews

    private let backgroundView = UIVisualEffectView(effect: GlassEffect.make())
    let scrollView = UIScrollView()
    private let contentView = UIView()
    let slidingPillView = UIView()
    private let dropHighlightView = UIView()
    let segmentStack = UIStackView()

    // MARK: - State

    private var currentState = TabGroupsSheetState(
        isPrivate: false,
        selectedGroupID: nil,
        standardCount: 0,
        privateCount: 0,
        groups: []
    )
    private(set) var segmentSelections: [PickerSelection] = []
    private(set) var segmentButtons: [UIButton] = []
    private(set) var activeIndex = 0
    private var isPanning = false
    private var panStartIndex = 0
    private var lastScrubNotified: PickerSelection?
    private var dropHoveredIndex: Int?
    private var needsScrollToActive = false
    private let feedbackGenerator = UISelectionFeedbackGenerator()
    private let panGesture = UIPanGestureRecognizer()

    var isOverflowing: Bool {
        max(scrollView.contentSize.width, contentView.bounds.width) > bounds.width + 1
    }

    // MARK: - Lifecycle

    override var intrinsicContentSize: CGSize {
        let buttonsWidth = segmentButtons.reduce(CGFloat(0)) { partial, button in
            let measured = ceil(button.intrinsicContentSize.width)
            return partial + min(Self.maxSegmentWidth, max(Self.minSegmentWidth, measured))
        }
        let spacingWidth = CGFloat(max(0, segmentButtons.count - 1)) * Self.segmentSpacing
        let totalWidth = buttonsWidth + spacingWidth + (Self.horizontalPadding * 2)
        return CGSize(width: max(Self.minBarWidth, totalWidth), height: Self.barHeight)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        setupGestures()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.layoutIfNeeded()
        contentView.layoutIfNeeded()
        segmentStack.layoutIfNeeded()
        let radius = bounds.height / 2
        backgroundView.layer.cornerRadius = radius
        backgroundView.clipsToBounds = true
        layer.cornerRadius = radius
        clipsToBounds = true
        updateScrollMetrics()

        if !isPanning, activeIndex < segmentButtons.count {
            positionPill(at: activeIndex, animated: false)
            if needsScrollToActive, bounds.width > 0 {
                needsScrollToActive = false
                scrollSegmentToVisible(at: activeIndex, animated: false)
            }
        }
    }

    // MARK: - Public Render

    func render(state: TabGroupsSheetState, animated: Bool = false) {
        let previousSelections = segmentSelections
        let previousActive = activeIndex
        currentState = state
        rebuildSegments(for: state)
        accessibilityLabel = "Tab groups picker"
        accessibilityValue = Self.compactTitle(for: state)
        accessibilityHint = "Tap selected pill for options, tap another segment or drag to switch"
        invalidateIntrinsicContentSize()
        needsScrollToActive = true
        setNeedsLayout()

        let structureChanged = previousSelections != segmentSelections
        let activeChanged = previousActive != activeIndex
        let shouldAnimate = animated && window != nil && (structureChanged || activeChanged)

        if shouldAnimate {
            UIView.animate(
                withDuration: 0.32,
                delay: 0,
                usingSpringWithDamping: 0.84,
                initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.superview?.layoutIfNeeded()
                self.layoutIfNeeded()
                if !self.isPanning, self.activeIndex < self.segmentButtons.count {
                    self.positionPill(at: self.activeIndex, animated: false)
                }
            }
            needsScrollToActive = false
            scrollSegmentToVisible(at: activeIndex, animated: true)
        } else if bounds.width > 0 {
            layoutIfNeeded()
            if !isPanning, activeIndex < segmentButtons.count {
                positionPill(at: activeIndex, animated: false)
                needsScrollToActive = false
                scrollSegmentToVisible(at: activeIndex, animated: false)
            }
        }
    }

    // MARK: - Setup

    private func setupHierarchy() {
        backgroundColor = .clear

        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.isUserInteractionEnabled = false
        addSubview(backgroundView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bounces = true
        scrollView.alwaysBounceVertical = false
        scrollView.clipsToBounds = true
        addSubview(scrollView)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.backgroundColor = .clear
        scrollView.addSubview(contentView)

        slidingPillView.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.38, alpha: 0.65)
                : UIColor(white: 1.0, alpha: 0.85)
        }
        slidingPillView.isUserInteractionEnabled = false
        slidingPillView.clipsToBounds = true
        contentView.addSubview(slidingPillView)

        dropHighlightView.backgroundColor = UIColor.tintColor.withAlphaComponent(0.22)
        dropHighlightView.layer.borderWidth = 1.5
        dropHighlightView.layer.borderColor = UIColor.tintColor.cgColor
        dropHighlightView.isUserInteractionEnabled = false
        dropHighlightView.isHidden = true
        dropHighlightView.clipsToBounds = true
        contentView.addSubview(dropHighlightView)

        segmentStack.axis = .horizontal
        segmentStack.alignment = .fill
        segmentStack.distribution = .fill
        segmentStack.spacing = Self.segmentSpacing
        segmentStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(segmentStack)

        let minContentWidth = contentView.widthAnchor.constraint(
            greaterThanOrEqualTo: scrollView.frameLayoutGuide.widthAnchor
        )
        minContentWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            heightAnchor.constraint(equalToConstant: Self.barHeight),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            contentView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            minContentWidth,

            segmentStack.leadingAnchor.constraint(
                greaterThanOrEqualTo: contentView.leadingAnchor,
                constant: Self.horizontalPadding
            ),
            segmentStack.trailingAnchor.constraint(
                lessThanOrEqualTo: contentView.trailingAnchor,
                constant: -Self.horizontalPadding
            ),
            segmentStack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            segmentStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            segmentStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4)
        ])

        isAccessibilityElement = false
        accessibilityIdentifier = "TabOverview.PickerBar"
        segmentStack.accessibilityIdentifier = "TabOverview.PickerBar"
    }

    private func setupGestures() {
        panGesture.delegate = self
        panGesture.addTarget(self, action: #selector(handlePan(_:)))
        panGesture.maximumNumberOfTouches = 1
        addGestureRecognizer(panGesture)
        addInteraction(UIDropInteraction(delegate: self))
    }

    private func updateScrollMetrics() {
        let overflows = contentView.bounds.width > scrollView.bounds.width + 1
        scrollView.isScrollEnabled = overflows && !isPanning
        scrollView.alwaysBounceHorizontal = overflows
    }

    // MARK: - Segments Construction

    private func rebuildSegments(for state: TabGroupsSheetState) {
        var newSelections: [PickerSelection] = []
        var newTitles: [String] = []

        newSelections.append(.private)
        newTitles.append("Private")

        let standardCountTitle = TabOverviewViewController.tabsCapsuleCountTitle(count: state.standardCount)
        newSelections.append(.allStandard)
        newTitles.append(standardCountTitle)

        for group in state.groups {
            guard let id = group.id else { continue }
            newSelections.append(.group(id))
            newTitles.append(group.title)
        }

        let current = Self.selection(
            isPrivate: state.isPrivate,
            selectedGroupID: state.selectedGroupID,
            groups: state.groups
        )
        let newActiveIndex = newSelections.firstIndex(of: current) ?? 1

        if segmentSelections == newSelections, segmentButtons.count == newTitles.count {
            for (index, button) in segmentButtons.enumerated() {
                let title = newTitles[index]
                if button.configuration?.title != title {
                    var config = button.configuration ?? UIButton.Configuration.plain()
                    config.title = title
                    button.configuration = config
                }
            }
            activeIndex = newActiveIndex
            updateButtonColors()
            return
        }

        for button in segmentButtons {
            segmentStack.removeArrangedSubview(button)
            button.removeFromSuperview()
        }
        segmentButtons.removeAll(keepingCapacity: true)
        segmentSelections.removeAll(keepingCapacity: true)

        for (selection, title) in zip(newSelections, newTitles) {
            appendSegment(title: title, selection: selection)
        }

        activeIndex = newActiveIndex
        updateButtonColors()
    }

    private func appendSegment(title: String, selection: PickerSelection) {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.titleLineBreakMode = .byTruncatingTail
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .systemFont(ofSize: 15, weight: .semibold)
            return outgoing
        }

        let button = PickerSegmentButton(configuration: config)
        button.titleLabel?.numberOfLines = 1
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let maxConstraint = button.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxSegmentWidth)
        maxConstraint.priority = .required
        let minConstraint = button.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minSegmentWidth)
        minConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([maxConstraint, minConstraint])

        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, let button, let index = self.segmentButtons.firstIndex(of: button) else { return }
            self.handleSegmentTap(at: index)
        }, for: .touchUpInside)

        if case let .group(groupID) = selection {
            button.menuProvider = { [weak self] in
                self?.groupMenuProvider?(groupID)
            }
            button.installContextMenu()
        }

        segmentStack.addArrangedSubview(button)
        segmentButtons.append(button)
        segmentSelections.append(selection)
    }

    private func updateButtonColors() {
        let groupValue = Self.compactTitle(for: currentState)
        for (index, button) in segmentButtons.enumerated() {
            let isActive = index == activeIndex
            let color: UIColor = isActive ? .label : .secondaryLabel
            if var config = button.configuration {
                config.baseForegroundColor = color
                button.configuration = config
            }
            button.accessibilityLabel = button.configuration?.title
            if isActive {
                button.accessibilityTraits = [.button, .selected]
                button.accessibilityValue = groupValue
                button.accessibilityHint = "Double tap for tab group options"
            } else {
                button.accessibilityTraits = .button
                button.accessibilityValue = nil
                if let title = button.configuration?.title {
                    button.accessibilityHint = "Double tap to switch to \(title)"
                } else {
                    button.accessibilityHint = "Double tap to switch tabs"
                }
            }
        }
    }

    private func positionPill(at index: Int, animated: Bool) {
        guard index < segmentButtons.count else { return }
        contentView.layoutIfNeeded()
        segmentStack.layoutIfNeeded()
        let button = segmentButtons[index]
        button.layoutIfNeeded()
        let buttonFrame = button.convert(button.bounds, to: contentView)
        guard buttonFrame.width > 0 else { return }

        slidingPillView.layer.cornerRadius = buttonFrame.height / 2
        if animated {
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                usingSpringWithDamping: 0.82,
                initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.slidingPillView.frame = buttonFrame
            }
        } else {
            slidingPillView.frame = buttonFrame
        }
    }

    func scrollSegmentToVisible(at index: Int, animated: Bool) {
        scrollView.layoutIfNeeded()
        contentView.layoutIfNeeded()
        let contentWidth = max(scrollView.contentSize.width, contentView.bounds.width)
        guard index < segmentButtons.count,
              contentWidth > scrollView.bounds.width + 1,
              scrollView.bounds.width > 0
        else { return }
        let button = segmentButtons[index]
        let frameInContent = button.convert(button.bounds, to: contentView)
        let targetCenterX = frameInContent.midX
        let rawOffsetX = targetCenterX - (scrollView.bounds.width / 2)
        let maxOffsetX = max(0, contentWidth - scrollView.bounds.width)
        let clampedX = min(max(0, rawOffsetX), maxOffsetX)
        scrollView.setContentOffset(CGPoint(x: clampedX, y: 0), animated: animated)
    }

    // MARK: - Interactions

    private func handleSegmentTap(at index: Int) {
        if index == activeIndex {
            onTap?()
        } else {
            selectSegment(at: index, animated: true, notify: true)
        }
    }

    private func selectSegment(at index: Int, animated: Bool, notify: Bool) {
        guard index < segmentSelections.count else { return }
        activeIndex = index
        updateButtonColors()
        positionPill(at: index, animated: animated)
        scrollSegmentToVisible(at: index, animated: animated)
        if notify {
            onScrubEnd?(segmentSelections[index])
        }
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            guard segmentSelections.count > 1 else { return }
            isPanning = true
            scrollView.isScrollEnabled = false
            panStartIndex = activeIndex
            lastScrubNotified = nil
            feedbackGenerator.prepare()
            updatePillForPan(inBar: pan.location(in: self))

        case .changed:
            guard isPanning else { return }
            updatePillForPan(inBar: pan.location(in: self))

        case .ended:
            guard isPanning else { return }
            isPanning = false
            updateScrollMetrics()
            let pointInStack = pan.location(in: segmentStack)
            let finalIndex = nearestIndex(to: pointInStack)
            if finalIndex < segmentSelections.count,
               segmentSelections[finalIndex] == lastScrubNotified
            {
                selectSegment(at: finalIndex, animated: true, notify: false)
            } else {
                selectSegment(at: finalIndex, animated: true, notify: true)
            }
            lastScrubNotified = nil

        case .cancelled, .failed:
            guard isPanning else { return }
            isPanning = false
            updateScrollMetrics()
            lastScrubNotified = nil
            selectSegment(at: panStartIndex, animated: true, notify: true)

        default:
            break
        }
    }

    private func updatePillForPan(inBar barPoint: CGPoint) {
        autoScrollIfNeeded(barPointX: barPoint.x)
        let stackPoint = convert(barPoint, to: segmentStack)
        let nearest = nearestIndex(to: stackPoint)
        if nearest != activeIndex {
            activeIndex = nearest
            feedbackGenerator.selectionChanged()
            updateButtonColors()
            if nearest < segmentSelections.count {
                let selection = segmentSelections[nearest]
                lastScrubNotified = selection
                onScrubSelect?(selection)
            }
        }

        guard nearest < segmentButtons.count else { return }
        let button = segmentButtons[nearest]
        let buttonFrame = button.convert(button.bounds, to: contentView)
        slidingPillView.layer.cornerRadius = buttonFrame.height / 2
        UIView.animate(
            withDuration: 0.2,
            delay: 0,
            usingSpringWithDamping: 0.85,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.slidingPillView.frame = buttonFrame
        }
    }

    private func autoScrollIfNeeded(barPointX: CGFloat) {
        guard isOverflowing, scrollView.bounds.width > 60 else { return }
        let edgeZone: CGFloat = 36
        let step: CGFloat = 12
        let maxOffsetX = max(0, scrollView.contentSize.width - scrollView.bounds.width)
        var offsetX = scrollView.contentOffset.x
        if barPointX < edgeZone {
            offsetX = max(0, offsetX - step)
        } else if barPointX > bounds.width - edgeZone {
            offsetX = min(maxOffsetX, offsetX + step)
        }
        if offsetX != scrollView.contentOffset.x {
            scrollView.contentOffset = CGPoint(x: offsetX, y: 0)
        }
    }

    private func nearestIndex(to point: CGPoint) -> Int {
        guard !segmentButtons.isEmpty else { return 0 }
        var best = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (index, button) in segmentButtons.enumerated() {
            let dist = abs(button.center.x - point.x)
            if dist < bestDist {
                bestDist = dist
                best = index
            }
        }
        return best
    }

    // MARK: - UIGestureRecognizerDelegate

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGesture {
            guard segmentSelections.count > 1 else { return false }
            let velocity = panGesture.velocity(in: self)
            guard abs(velocity.x) >= abs(velocity.y) else { return false }
            if isOverflowing {
                // When overflowing, scrubbing starts from the active pill so inactive areas scroll freely.
                let touchInContent = panGesture.location(in: contentView)
                return slidingPillView.frame.insetBy(dx: -8, dy: -6).contains(touchInContent)
            }
            return true
        }
        return true
    }

    // MARK: - UIDropInteractionDelegate

    func dropInteraction(_: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.localDragSession != nil && session.items.contains { $0.localObject is UUID }
    }

    func dropInteraction(_: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard session.localDragSession != nil else {
            clearDropHighlight()
            return UIDropProposal(operation: .forbidden)
        }
        let stackPoint = session.location(in: segmentStack)
        let candidateIndex = nearestIndex(to: stackPoint)
        guard candidateIndex < segmentSelections.count else {
            clearDropHighlight()
            return UIDropProposal(operation: .forbidden)
        }
        let targetSelection = segmentSelections[candidateIndex]
        // Private tabs stay strictly ephemeral and never accept cross-mode drops.
        guard targetSelection != .private else {
            clearDropHighlight()
            return UIDropProposal(operation: .forbidden)
        }
        updateDropHighlight(at: candidateIndex)
        return UIDropProposal(operation: .move)
    }

    func dropInteraction(_: UIDropInteraction, sessionDidExit _: UIDropSession) {
        clearDropHighlight()
    }

    func dropInteraction(_: UIDropInteraction, sessionDidEnd _: UIDropSession) {
        clearDropHighlight()
    }

    func dropInteraction(_: UIDropInteraction, performDrop session: UIDropSession) {
        let stackPoint = session.location(in: segmentStack)
        let candidateIndex = nearestIndex(to: stackPoint)
        clearDropHighlight()
        guard candidateIndex < segmentSelections.count else { return }
        let targetSelection = segmentSelections[candidateIndex]
        guard targetSelection != .private else { return }
        let droppedIDs = session.items.compactMap { $0.localObject as? UUID }
        guard !droppedIDs.isEmpty else { return }
        feedbackGenerator.selectionChanged()
        onDropTabIDs?(droppedIDs, targetSelection)
    }

    private func updateDropHighlight(at index: Int) {
        guard index < segmentButtons.count else {
            clearDropHighlight()
            return
        }
        if dropHoveredIndex != index {
            dropHoveredIndex = index
            feedbackGenerator.selectionChanged()
        }
        let button = segmentButtons[index]
        let frame = button.convert(button.bounds, to: contentView)
        dropHighlightView.frame = frame
        dropHighlightView.layer.cornerRadius = frame.height / 2
        dropHighlightView.isHidden = false
    }

    private func clearDropHighlight() {
        dropHoveredIndex = nil
        dropHighlightView.isHidden = true
    }
}

/// Segment button supporting long-press context menus without blocking single-tap switching.
@MainActor
private final class PickerSegmentButton: UIButton {
    var menuProvider: (@MainActor () -> UIMenu?)?

    func installContextMenu() {
        isContextMenuInteractionEnabled = true
        showsMenuAsPrimaryAction = false
    }

    override func contextMenuInteraction(
        _: UIContextMenuInteraction,
        configurationForMenuAtLocation _: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard menuProvider != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.menuProvider?()
        }
    }
}
