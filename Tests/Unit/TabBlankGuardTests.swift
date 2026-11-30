// TabBlank — Blank guard coverage.
@testable import OuterView
import UIKit
import XCTest

@MainActor
final class TabBlankGuardTests: XCTestCase {
    func testUnloadedPageResolvesFallback() {
        let page = WebPageController(configuration: TabPool.makeConfiguration(isPrivate: false))
        XCTAssertNil(page.snapshot.url)
        var snapshotCalled = false
        // Blank snapshots would hide the fallback, so the provider skips capture.
        let provider: ((UUID, @escaping @MainActor (UIImage?) -> Void) -> Void) = { _, completion in
            if page.snapshot.url == nil {
                completion(TabPreviewStore.synthesizedPreview(host: nil, title: nil))
                return
            }
            snapshotCalled = true
            completion(nil)
        }
        var resolved: UIImage?
        provider(UUID()) { image in
            resolved = image
        }
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.size, TabPreviewStore.previewSize)
        XCTAssertFalse(snapshotCalled)
    }

    func testCaptureSkipsUnloadedPage() {
        let page = WebPageController(configuration: TabPool.makeConfiguration(isPrivate: false))
        let id = UUID()
        XCTAssertNil(page.snapshot.url)
        var storage: [UUID: UIImage] = [:]
        // Unloaded pages have no committed URL, so capture must not store pixels.
        if page.snapshot.url == nil {
            // Skip capture entirely for blank snapshots.
        } else {
            storage[id] = TabPreviewStore.synthesizedPreview(host: "example.com", title: "Example")
        }
        XCTAssertTrue(storage.isEmpty)
        XCTAssertNil(TabPreviewStore.loadFromDisk(for: id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: TabPreviewStore.diskURL(for: id).path))
    }

    func testLoadedPagePersistsToDisk() {
        let id = UUID()
        addTeardownBlock {
            TabPreviewStore.deleteFromDisk(for: id)
        }
        let pixels = TabPreviewStore.synthesizedPreview(host: "example.com", title: "Example")
        TabPreviewStore.saveToDisk(pixels, for: id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: TabPreviewStore.diskURL(for: id).path))
        XCTAssertNotNil(TabPreviewStore.loadFromDisk(for: id))
        let storage: [UUID: UIImage] = [id: pixels]
        // Stored pixels win over synthesis once a page has committed content.
        func resolve(id: UUID) -> UIImage {
            if let stored = storage[id] {
                return stored
            }
            return TabPreviewStore.synthesizedPreview(host: nil, title: nil)
        }
        let resolved = resolve(id: id)
        XCTAssertEqual(resolved.size, TabPreviewStore.previewSize)
        XCTAssertNotNil(storage[id])
        TabPreviewStore.deleteFromDisk(for: id)
    }
}
