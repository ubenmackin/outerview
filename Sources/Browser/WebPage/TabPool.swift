// WebPage — Pooled tab controllers plus shared configurations.

import Foundation
import WebKit

/// Owns one WebPageController per tab, keyed by tab id, with a shared
/// WKWebViewConfiguration per browsing mode.
@MainActor
final class TabPool {
    /// Overview-ordered entry; `page` is nil while the tab's web view is
    /// evicted (recreated on the next activation).
    struct PageEntry {
        let id: UUID
        let page: WebPageController?
    }

    static let livePageLimit = 30

    /// nonPersistent() vends a fresh instance per call (unlike the default()
    /// singleton), so share one store per active private session and rotate it
    /// when all private tabs close or website data clears.
    private static var sharedPrivateStore = WKWebsiteDataStore.nonPersistent()

    private struct Entry {
        var id: UUID
        var isPrivate: Bool
        var page: WebPageController?
        var lastActiveAt: Date
    }

    private var entries: [Entry] = []
    private let defaults: UserDefaults
    private var privateStore: WKWebsiteDataStore
    private let normalConfiguration: WKWebViewConfiguration
    private var privateConfiguration: WKWebViewConfiguration

    init(defaults: UserDefaults = .standard) {
        let store = Self.sharedPrivateStore
        self.defaults = defaults
        self.privateStore = store
        self.normalConfiguration = Self.makeConfiguration(isPrivate: false, privateStore: store, defaults: defaults)
        self.privateConfiguration = Self.makeConfiguration(isPrivate: true, privateStore: store, defaults: defaults)
    }

    static func makeConfiguration(isPrivate: Bool, defaults: UserDefaults = .standard) -> WKWebViewConfiguration {
        makeConfiguration(isPrivate: isPrivate, privateStore: sharedPrivateStore, defaults: defaults)
    }

    private static func makeConfiguration(
        isPrivate: Bool,
        privateStore: WKWebsiteDataStore,
        defaults _: UserDefaults = .standard
    ) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        // One data store per mode: normal tabs share the persistent default
        // store, private tabs share the active non-persistent store so nothing
        // (cookies, cache, offline data) survives the session.
        configuration.websiteDataStore = isPrivate
            ? privateStore
            : WKWebsiteDataStore.default()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true

        // WKWebView copies its configuration, so the prototype controller never
        // drives a live view; each page installs rules into its own controller
        // below, reading the persisted flag at creation time.
        return configuration
    }

    /// Wipes the outgoing ephemeral store and rotates to a fresh non-persistent store
    /// so closing a private session clears cookies and web storage immediately.
    func resetPrivateSessionStore() async {
        let oldStore = privateStore
        let fresh = WKWebsiteDataStore.nonPersistent()
        privateStore = fresh
        Self.sharedPrivateStore = fresh
        privateConfiguration = Self.makeConfiguration(isPrivate: true, privateStore: fresh, defaults: defaults)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await oldStore.removeData(ofTypes: types, modifiedSince: .distantPast)
    }

    /// In-order pages for the tab overview.
    var pages: [PageEntry] {
        entries.map { PageEntry(id: $0.id, page: $0.page) }
    }

    func create(_ record: TabRecord) {
        create(id: record.id, isPrivate: record.isPrivate)
    }

    func create(id: UUID, isPrivate: Bool) {
        upsert(id: id, isPrivate: isPrivate, page: nil)
    }

    func create(id: UUID, isPrivate: Bool, page: WebPageController) {
        upsert(id: id, isPrivate: isPrivate, page: page)
    }

    func delete(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    /// Registers a restored tab without allocating its web view. The page
    /// materializes on the next activation, so a large restored strip never
    /// allocates up front and the live cap only applies to real activity.
    /// Seeded with the persisted recency so cross-launch eviction order holds.
    func reserve(_ record: TabRecord) {
        guard entries.firstIndex(where: { $0.id == record.id }) == nil else { return }
        entries.append(
            Entry(
                id: record.id,
                isPrivate: record.isPrivate,
                page: nil,
                lastActiveAt: record.lastActiveAt
            )
        )
    }

    /// Registers an id without a page; used when only the mode is known.
    func reserve(id: UUID, isPrivate: Bool) {
        guard entries.firstIndex(where: { $0.id == id }) == nil else { return }
        entries.append(
            Entry(
                id: id,
                isPrivate: isPrivate,
                page: nil,
                lastActiveAt: Date()
            )
        )
    }

    /// Activates a tab: returns its live page, recreating it first when the
    /// page was evicted earlier.
    func page(for id: UUID) -> WebPageController? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        entries[index].lastActiveAt = Date()
        if let page = entries[index].page {
            return page
        }
        let page = WebPageController(configuration: configuration(isPrivate: entries[index].isPrivate))
        entries[index].page = page
        installBlocking(for: page)
        evictIfNeeded(excluding: id)
        return page
    }

    /// Pure liveness read without touching recency; page(for:) would fault
    /// the page back in, so selection capture uses this to avoid allocation.
    @MainActor func isLive(id: UUID) -> Bool {
        entries.first(where: { $0.id == id })?.page != nil
    }

    func configuration(isPrivate: Bool) -> WKWebViewConfiguration {
        isPrivate ? privateConfiguration : normalConfiguration
    }

    // MARK: - Private

    private func upsert(id: UUID, isPrivate: Bool, page: WebPageController?) {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            // Re-creating an existing tab keeps its page and order.
            if let page {
                entries[index].page = page
            }
            entries[index].lastActiveAt = Date()
            return
        }
        let resolved = page ?? WebPageController(configuration: configuration(isPrivate: isPrivate))
        installBlocking(for: resolved)
        entries.append(
            Entry(
                id: id,
                isPrivate: isPrivate,
                page: resolved,
                lastActiveAt: Date()
            )
        )
        evictIfNeeded(excluding: nil)
    }

    /// Copies of the shared configuration miss later rule installs, so each
    /// new page installs directly into its own controller serialized alongside
    /// user blocker toggles.
    private func installBlocking(for page: WebPageController) {
        let controller = page.webView.configuration.userContentController
        Task { @MainActor [weak self] in
            await ContentBlockerService.shared.registerAndSyncController(controller) { [weak self] in
                guard let self else { return false }
                return self.defaults.object(forKey: SettingsViewModel.blockTrackersDefaultsKey) as? Bool ?? true
            }
        }
    }

    /// Owner captures pixels via capturePreview before eviction, so niling
    /// a page here frees WebContent memory without clearing stored images.
    private func evictIfNeeded(excluding excludedID: UUID?) {
        while entries.filter({ $0.page != nil }).count > Self.livePageLimit {
            // The just-recreated page is excluded so an activation can never
            // evict itself; with no eligible victim the loop exits.
            guard let victim = entries
                .enumerated()
                .filter({ $0.element.page != nil && $0.element.id != excludedID })
                .min(by: { $0.element.lastActiveAt < $1.element.lastActiveAt })
            else { break }
            entries[victim.offset].page = nil
        }
    }
}
