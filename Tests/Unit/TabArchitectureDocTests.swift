// TabDocs — Architecture parity coverage.
import Foundation
import XCTest

final class TabArchitectureDocTests: XCTestCase {
    private func architectureText() throws -> String {
        let here = URL(fileURLWithPath: #filePath)
        var directory = here.deletingLastPathComponent()
        // Tests run from a derived bundle, so walk up to the workspace root.
        for _ in 0 ..< 8 {
            let candidate = directory.appendingPathComponent("ARCHITECTURE.md")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try String(contentsOf: candidate, encoding: .utf8)
            }
            directory = directory.deletingLastPathComponent()
        }
        throw NSError(domain: "TabArchitectureDocTests", code: 1)
    }

    func testArchitectureDocumentsPreviewParity() throws {
        let text = try architectureText()
        XCTAssertTrue(text.contains("TabPreviewLoader"))
        XCTAssertTrue(text.contains("Library/Caches/tabPreviews"))
        XCTAssertTrue(text.contains("5 live views"))
        XCTAssertTrue(text.contains("livePageLimit"))
    }

    func testDocMatchesScope() throws {
        let text = try architectureText()
        XCTAssertTrue(text.contains("TabScope"))
        XCTAssertTrue(text.contains("privateBrowsing"))
        XCTAssertTrue(text.contains("standard"))
        XCTAssertTrue(text.contains("group"))
    }
}
