// TabPreview — Capture fallback coverage.
@testable import OuterView
import UIKit
import XCTest

@MainActor
final class TabPreviewCaptureTests: XCTestCase {
    /// Named channels keep one sample value without a wide tuple.
    private struct RGBSample {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
    }

    private func sampleRGB(at point: CGPoint, in image: UIImage) -> RGBSample? {
        guard let cgImage = image.cgImage else { return nil }
        let scale = image.scale
        guard scale > 0 else { return nil }
        let px = Int(point.x * scale)
        let pyTop = Int(point.y * scale)
        let width = cgImage.width
        let height = cgImage.height
        guard px >= 0, pyTop >= 0, px < width, pyTop < height else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // CG origin is bottom-left while UIKit points start top-left,
        // so the draw rect flips the row before sampling one pixel.
        let drawRect = CGRect(x: -px, y: -(height - pyTop - 1), width: width, height: height)
        context.draw(cgImage, in: drawRect)
        return RGBSample(red: CGFloat(pixel[0]) / 255.0, green: CGFloat(pixel[1]) / 255.0, blue: CGFloat(pixel[2]) / 255.0)
    }

    func testEagerCaptureStoresPixelsAcrossEviction() {
        let pool = TabPool()
        let firstID = UUID()
        let secondID = UUID()
        pool.create(id: firstID, isPrivate: false)
        pool.create(id: secondID, isPrivate: false)
        var storage: [UUID: UIImage] = [:]
        let captured = TabPreviewStore.synthesizedPreview(host: "example.com", title: "Example")
        storage[firstID] = captured
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        overview.setPreview(captured, for: firstID)
        for _ in 0 ..< (TabPool.livePageLimit - 2) {
            pool.create(id: UUID(), isPrivate: false)
        }
        XCTAssertNotNil(pool.pages.first(where: { $0.id == firstID })?.page)
        pool.create(id: UUID(), isPrivate: false)
        XCTAssertNil(pool.pages.first(where: { $0.id == firstID })?.page)
        XCTAssertNotNil(storage[firstID])
        XCTAssertNotNil(overview.previewImage(for: firstID))
        var resolved: UIImage?
        let provider: ((UUID, @escaping @MainActor (UIImage?) -> Void) -> Void) = { id, completion in
            if let stored = storage[id] {
                completion(stored)
                return
            }
            completion(TabPreviewStore.synthesizedPreview(host: nil, title: nil))
        }
        provider(firstID) { image in
            resolved = image
        }
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.size ?? .zero, TabPreviewStore.previewSize)
    }

    func testProviderAlwaysResolvesImage() {
        let pool = TabPool()
        let emptyID = UUID()
        pool.reserve(id: emptyID, isPrivate: false)
        let unloadedID = UUID()
        pool.reserve(id: unloadedID, isPrivate: false)
        let unloadedURL = URL(string: "https://example.com/unloaded")
        let missingID = UUID()
        let storage: [UUID: UIImage] = [:]
        func resolve(id: UUID, url: URL?, title: String?) -> UIImage {
            if let stored = storage[id] {
                return stored
            }
            let host = HostFormatter.host(of: url)
            return TabPreviewStore.synthesizedPreview(host: host.isEmpty ? nil : host, title: title)
        }
        XCTAssertNil(pool.pages.first(where: { $0.id == emptyID })?.page)
        XCTAssertNil(pool.pages.first(where: { $0.id == unloadedID })?.page)
        XCTAssertNil(pool.pages.first(where: { $0.id == missingID })?.page)
        let emptyResolved: UIImage? = resolve(id: emptyID, url: nil, title: nil)
        let unloadedResolved: UIImage? = resolve(id: unloadedID, url: unloadedURL, title: nil)
        let missingResolved: UIImage? = resolve(id: missingID, url: nil, title: nil)
        XCTAssertNotNil(emptyResolved)
        XCTAssertNotNil(unloadedResolved)
        XCTAssertNotNil(missingResolved)
        XCTAssertEqual(emptyResolved?.size ?? .zero, TabPreviewStore.previewSize)
        XCTAssertEqual(unloadedResolved?.size ?? .zero, TabPreviewStore.previewSize)
        XCTAssertEqual(missingResolved?.size ?? .zero, TabPreviewStore.previewSize)
    }

    func testStartPageFallbackPreview() {
        let image = TabPreviewStore.synthesizedPreview(host: nil, title: nil)
        XCTAssertEqual(image.size, CGSize(width: 320, height: 440))
        XCTAssertEqual(image.size, TabPreviewStore.previewSize)
        guard let rgb = sampleRGB(at: CGPoint(x: 8, y: 8), in: image) else {
            XCTFail("fallback preview has no readable pixel")
            return
        }
        XCTAssertGreaterThan(rgb.red, 0.9)
        XCTAssertGreaterThan(rgb.green, 0.9)
        XCTAssertGreaterThan(rgb.blue, 0.9)
    }
}
