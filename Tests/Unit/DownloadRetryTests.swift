// Downloads — Retry stash plus fail-closed path coverage.

import Foundation
@testable import OuterView
import XCTest

@MainActor
final class DownloadRetryTests: XCTestCase {
    private func makeManager() throws -> (DownloadsManager, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let manager = DownloadsManager(directoryURL: root)
        return (manager, root)
    }

    func testRetryReEnqueuesStashedRequest() throws {
        let (manager, root) = try makeManager()
        let service = BackgroundDownloadService.shared
        let previousManager = service.manager
        service.manager = manager
        defer {
            service.manager = previousManager
            try? FileManager.default.removeItem(at: root)
        }

        let request = try URLRequest(url: XCTUnwrap(URL(string: "https://example.com/report.pdf")))
        let id = try XCTUnwrap(service.start(request: request, suggestedName: "report.pdf"))
        XCTAssertTrue(service.hasStashedRequest(for: id))

        manager.failDownload(id: id, reason: "lost")
        XCTAssertEqual(manager.rows.first(where: { $0.id == id })?.state, .failed("lost"))

        XCTAssertTrue(service.retry(id: id))
        XCTAssertEqual(manager.rows.first(where: { $0.id == id })?.state, .inProgress)
    }

    func testRetryWithoutStashReturnsFalse() throws {
        let (manager, root) = try makeManager()
        let service = BackgroundDownloadService.shared
        let previousManager = service.manager
        service.manager = manager
        defer {
            service.manager = previousManager
            try? FileManager.default.removeItem(at: root)
        }

        let id = manager.registerRow(name: "orphan.zip", fileURL: nil)
        manager.failDownload(id: id, reason: "lost")

        XCTAssertFalse(service.hasStashedRequest(for: id))
        XCTAssertFalse(service.retry(id: id))
        XCTAssertEqual(manager.rows.first(where: { $0.id == id })?.state, .failed("lost"))
    }

    func testCancelClearsStash() throws {
        let (manager, root) = try makeManager()
        let service = BackgroundDownloadService.shared
        let previousManager = service.manager
        service.manager = manager
        manager.backgroundService = service
        defer {
            service.manager = previousManager
            manager.backgroundService = nil
            try? FileManager.default.removeItem(at: root)
        }

        let request = try URLRequest(url: XCTUnwrap(URL(string: "https://example.com/cancelled.zip")))
        let id = try XCTUnwrap(service.start(request: request, suggestedName: "cancelled.zip"))
        XCTAssertTrue(service.hasStashedRequest(for: id))

        manager.cancel(id: id)
        XCTAssertFalse(service.hasStashedRequest(for: id))
        XCTAssertFalse(service.retry(id: id))
    }
}
