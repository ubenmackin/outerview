// StartPage — Unified start surface with scrollable recents.

import os
import UIKit

/// Navigation hook for start page rows. Taps reduce to a URL; the owner loads
/// it into the active tab, which dismisses the start page.
@MainActor
protocol StartPageViewDelegate: AnyObject {
    func startPage(_ view: StartPageView, didOpenURL url: URL)
}

/// No-URL content for a new or restored-clean tab: favorites grid plus
/// recently-visited rows over a scroll view. Recents collapse fully when
/// empty; zero favorites swap the grid for two prompt tiles.
@MainActor
final class StartPageView: UIView {
    weak var delegate: StartPageViewDelegate?
    var onImportTapped: (@MainActor () -> Void)?
    var onDeleteFavorite: (@MainActor (UUID) -> Void)?
    var onOpenInNewTab: (@MainActor (URL) -> Void)?
    var onOpenURLsInBackground: (@MainActor ([URL]) -> Void)?
    var onOpenURLsInTabGroup: (@MainActor ([URL], TabGroup) -> Void)?
    var onOpenURLsInNewTabGroup: (@MainActor ([URL], String) -> Void)?
    var onRequestEdit: (@MainActor (BookmarkEditorTarget) -> Void)?
    var tabGroupsProvider: (@MainActor () -> [TabGroup])?

    let viewModel: StartPageViewModel

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let favoritesHeaderStack = UIStackView()
    private let folderBackButton = UIButton(type: .system)
    private let favoritesHeaderLabel = UILabel()
    private let favoritesGridView: FavoritesGridView
    private var gridHeightConstraint: NSLayoutConstraint?
    private let emptyStateStack = UIStackView()
    private let importTile = DashedPromptTile()
    private let addCurrentPageTile = DashedPromptTile()
    private let recentsHeaderLabel = UILabel()
    private let recentsStack = UIStackView()

    init(viewModel: StartPageViewModel) {
        self.viewModel = viewModel
        favoritesGridView = FavoritesGridView(bookmarkStore: viewModel.store, isScrollEnabled: false)
        super.init(frame: .zero)
        favoritesGridView.onOpenBookmark = { [weak self] url in
            guard let self else { return }
            self.delegate?.startPage(self, didOpenURL: url)
        }
        favoritesGridView.onDeleteItem = { [weak self] id in
            guard let self else { return }
            if let onDeleteFavorite = self.onDeleteFavorite {
                onDeleteFavorite(id)
            } else {
                do {
                    try self.viewModel.deleteItem(id: id)
                } catch {
                    Logger(subsystem: "com.volcrypt.OuterView", category: "StartPage")
                        .error("deleteFavorite failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            self.reload()
        }
        favoritesGridView.onOpenInNewTab = { [weak self] url in
            self?.onOpenInNewTab?(url)
        }
        favoritesGridView.onOpenURLsInBackground = { [weak self] urls in
            self?.onOpenURLsInBackground?(urls)
        }
        favoritesGridView.onOpenURLsInTabGroup = { [weak self] urls, group in
            self?.onOpenURLsInTabGroup?(urls, group)
        }
        favoritesGridView.onOpenURLsInNewTabGroup = { [weak self] urls, name in
            self?.onOpenURLsInNewTabGroup?(urls, name)
        }
        favoritesGridView.onRequestEdit = { [weak self] target in
            self?.onRequestEdit?(target)
        }
        favoritesGridView.tabGroupsProvider = { [weak self] in
            self?.tabGroupsProvider?() ?? []
        }
        favoritesGridView.onNavigationChange = { [weak self] in
            self?.syncFavoritesHeader()
            self?.updateGridHeight()
        }
        setupHierarchy()
        observeHorizontalSizeClass()
        reload()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload() {
        viewModel.reload()
        favoritesGridView.reload()
        syncFavoritesHeader()
        let favoritesEmpty = favoritesGridView.items.isEmpty
        let recentsEmpty = viewModel.isRecentsEmpty
        favoritesGridView.isHidden = favoritesEmpty
        emptyStateStack.isHidden = !favoritesEmpty || !favoritesGridView.isAtRoot
        addCurrentPageTile.isEnabled = viewModel.canAddCurrentPage
        addCurrentPageTile.alpha = viewModel.canAddCurrentPage ? 1 : 0.5
        recentsHeaderLabel.isHidden = recentsEmpty || !favoritesGridView.isAtRoot
        recentsStack.isHidden = recentsEmpty || !favoritesGridView.isAtRoot
        rebuildRecentRows()
        updateGridHeight()
        setNeedsLayout()
    }

    func updateActivePage(url: URL?, title: String?, isPrivate: Bool = true) {
        viewModel.updateActivePage(url: url, title: title, isPrivate: isPrivate)
        addCurrentPageTile.isEnabled = viewModel.canAddCurrentPage
        addCurrentPageTile.alpha = viewModel.canAddCurrentPage ? 1 : 0.5
    }

    /// Extra bottom room, beyond the safe area, so the last row scrolls
    /// clear of the floating address pill.
    func setBottomChromeInset(_ inset: CGFloat) {
        // Reasserted on every inset update so short lists stay draggable.
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        guard scrollView.contentInset.bottom != inset else { return }
        scrollView.contentInset.bottom = inset
        scrollView.verticalScrollIndicatorInsets.bottom = inset
        // Clamp stale offset after shrink so short lists park at top.
        let minY = -scrollView.adjustedContentInset.top
        let maxY = scrollView.contentSize.height - scrollView.bounds.height + inset
        let clampedY = min(max(scrollView.contentOffset.y, minY), max(maxY, minY))
        if scrollView.contentOffset.y != clampedY {
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: clampedY), animated: false)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateGridHeight()
    }

    // MARK: - Private

    private func observeHorizontalSizeClass() {
        // Grid density follows size class; bounds-driven sizing stays in layoutSubviews.
        _ = registerForTraitChanges([UITraitHorizontalSizeClass.self]) { @MainActor (owner: StartPageView, previous: UITraitCollection) in
            if previous.horizontalSizeClass != owner.traitCollection.horizontalSizeClass {
                owner.updateGridHeight()
            }
        }
    }

    private func setupHierarchy() {
        backgroundColor = .systemBackground

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.backgroundColor = .clear
        // Drag dismisses keyboard; bounce keeps short lists scrollable.
        scrollView.keyboardDismissMode = .onDrag
        scrollView.alwaysBounceVertical = true
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor)
        ])

        contentStack.axis = .vertical
        contentStack.spacing = 16
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16
            ),
            contentStack.trailingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16
            ),
            contentStack.bottomAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16
            ),
            contentStack.widthAnchor.constraint(
                equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32
            )
        ])

        favoritesHeaderStack.axis = .horizontal
        favoritesHeaderStack.spacing = 8
        favoritesHeaderStack.alignment = .center
        favoritesHeaderStack.translatesAutoresizingMaskIntoConstraints = false

        folderBackButton.setImage(UIImage(systemName: "chevron.backward"), for: .normal)
        folderBackButton.setTitle(" Favorites", for: .normal)
        folderBackButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        folderBackButton.titleLabel?.adjustsFontForContentSizeCategory = true
        folderBackButton.accessibilityLabel = "Back to Favorites"
        folderBackButton.isHidden = true
        folderBackButton.addAction(UIAction { [weak self] _ in
            self?.favoritesGridView.popFolder()
        }, for: .touchUpInside)
        favoritesHeaderStack.addArrangedSubview(folderBackButton)

        favoritesHeaderLabel.text = "Favorites"
        favoritesHeaderLabel.font = .preferredFont(forTextStyle: .headline)
        favoritesHeaderLabel.adjustsFontForContentSizeCategory = true
        favoritesHeaderLabel.accessibilityIdentifier = "StartPage.FavoritesHeader"
        favoritesHeaderStack.addArrangedSubview(favoritesHeaderLabel)

        contentStack.addArrangedSubview(favoritesHeaderStack)

        favoritesGridView.translatesAutoresizingMaskIntoConstraints = false
        favoritesGridView.accessibilityIdentifier = "StartPage.FavoritesGrid"
        contentStack.addArrangedSubview(favoritesGridView)
        let gridHeight = favoritesGridView.heightAnchor.constraint(equalToConstant: 0)
        gridHeight.isActive = true
        gridHeightConstraint = gridHeight

        emptyStateStack.axis = .horizontal
        emptyStateStack.spacing = 12
        emptyStateStack.distribution = .fillEqually
        emptyStateStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(emptyStateStack)

        importTile.setTitle("Import from Safari…", for: .normal)
        importTile.accessibilityIdentifier = "StartPage.ImportTile"
        importTile.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onImportTapped?()
        }, for: .touchUpInside)
        emptyStateStack.addArrangedSubview(importTile)
        importTile.heightAnchor.constraint(equalToConstant: 92).isActive = true

        addCurrentPageTile.setTitle("Add Current Page", for: .normal)
        addCurrentPageTile.accessibilityIdentifier = "StartPage.AddCurrentPageTile"
        addCurrentPageTile.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            do {
                try self.viewModel.addCurrentPage()
            } catch {
                Logger(subsystem: "com.volcrypt.OuterView", category: "StartPage")
                    .error("addCurrentPage failed: \(error.localizedDescription, privacy: .public)")
            }
            self.reload()
        }, for: .touchUpInside)
        emptyStateStack.addArrangedSubview(addCurrentPageTile)

        recentsHeaderLabel.text = "Recently Visited"
        recentsHeaderLabel.font = .preferredFont(forTextStyle: .headline)
        recentsHeaderLabel.adjustsFontForContentSizeCategory = true
        recentsHeaderLabel.accessibilityIdentifier = "StartPage.RecentsHeader"
        contentStack.addArrangedSubview(recentsHeaderLabel)

        recentsStack.axis = .vertical
        recentsStack.spacing = 4
        recentsStack.accessibilityIdentifier = "StartPage.RecentsList"
        contentStack.addArrangedSubview(recentsStack)
    }

    private func syncFavoritesHeader() {
        if favoritesGridView.isAtRoot {
            folderBackButton.isHidden = true
            favoritesHeaderLabel.text = "Favorites"
        } else {
            folderBackButton.isHidden = false
            favoritesHeaderLabel.text = favoritesGridView.currentTitle
        }
    }

    private func contentWidthForColumns() -> CGFloat {
        let scrollWidth = scrollView.bounds.width
        if scrollWidth > 0 {
            return scrollWidth - 32
        }
        // Before first layout the scroll view has no width; fall back to the
        // view width so the initial grid still resolves to a valid density.
        guard bounds.width > 0 else { return 1 }
        return max(bounds.width - 32, 1)
    }

    private func updateGridHeight() {
        let count = favoritesGridView.items.count
        guard !favoritesGridView.isHidden, count > 0 else { return }
        let columns = StartPageViewModel.columnCount(for: traitCollection)
        let gridWidth = contentWidthForColumns()
        let size = FavoritesGridView.itemSize(forContentWidth: max(gridWidth - 32, 1), columns: columns)
        let rows = (count + columns - 1) / columns
        let total = CGFloat(rows) * size.height + CGFloat(max(rows - 1, 0)) * 16 + 32
        if gridHeightConstraint?.constant != total {
            gridHeightConstraint?.constant = total
        }
    }

    private static func roundFavicon(_ image: UIImage, size: CGFloat = 26, cornerRadius: CGFloat = 6) -> UIImage {
        let targetSize = CGSize(width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: targetSize)
            UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius).addClip()
            image.draw(in: rect)
        }
    }

    private func rebuildRecentRows() {
        for arranged in recentsStack.arrangedSubviews {
            recentsStack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        for entry in viewModel.recents {
            let url = entry.url
            var configuration = UIButton.Configuration.plain()
            configuration.baseForegroundColor = .label
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.foregroundColor = UIColor.label
                outgoing.font = UIFont.preferredFont(forTextStyle: .body)
                return outgoing
            }
            configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.foregroundColor = UIColor.secondaryLabel
                outgoing.font = UIFont.preferredFont(forTextStyle: .subheadline)
                return outgoing
            }
            configuration.image = Self.roundFavicon(FaviconService.shared.cachedFaviconOrMonogram(for: url, size: 26))
            configuration.imagePadding = 12
            configuration.title = HostFormatter.displayTitle(url: url, title: entry.title.isEmpty ? nil : entry.title)
            configuration.subtitle = HostFormatter.displayTitle(url: url, title: HostFormatter.host(of: url))
            configuration.contentInsets = NSDirectionalEdgeInsets(
                top: 8, leading: 4, bottom: 8, trailing: 4
            )
            let button = UIButton(configuration: configuration)
            button.contentHorizontalAlignment = .leading
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.subtitleLabel?.lineBreakMode = .byTruncatingTail
            button.accessibilityIdentifier = "StartPage.RecentRow.\(url.absoluteString)"
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                // Fail closed: non-web schemes never leave the start page.
                guard URLNormalizer.isLoadable(url) else { return }
                self.delegate?.startPage(self, didOpenURL: url)
            }, for: .touchUpInside)

            Task { [weak button, targetURL = url] in
                let fetched = await FaviconService.shared.favicon(for: targetURL, size: 26)
                guard let button else { return }
                var config = button.configuration
                config?.image = Self.roundFavicon(fetched)
                button.configuration = config
            }

            recentsStack.addArrangedSubview(button)
        }
    }
}

// MARK: - Dashed prompt tile

private final class DashedPromptTile: UIButton {
    private let dashLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        var configuration = UIButton.Configuration.plain()
        configuration.titleLineBreakMode = .byWordWrapping
        self.configuration = configuration
        titleLabel?.numberOfLines = 2
        titleLabel?.textAlignment = .center
        backgroundColor = .clear
        dashLayer.fillColor = UIColor.clear.cgColor
        dashLayer.strokeColor = UIColor.secondaryLabel.cgColor
        dashLayer.lineWidth = 1.5
        dashLayer.lineDashPattern = [6, 4]
        layer.addSublayer(dashLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dashLayer.frame = bounds
        dashLayer.path = UIBezierPath(
            roundedRect: bounds.insetBy(dx: 1, dy: 1),
            cornerRadius: 12
        ).cgPath
    }
}
