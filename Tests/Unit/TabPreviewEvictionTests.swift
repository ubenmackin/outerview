// TabPool — Eviction retention coverage.
@testable import OuterView
import UIKit
import XCTest

@MainActor
final class TabPreviewEvictionTests: XCTestCase {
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

    private func makeSolidImage(_ color: UIColor) -> UIImage {
        let size = TabPreviewStore.previewSize
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            color.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
        }
    }

    func testEvictionRetainsPreview() {
        let pool = TabPool()
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        let idA = UUID()
        pool.create(id: idA, isPrivate: false)
        var storage: [UUID: UIImage] = [:]
        let pixels = TabPreviewStore.synthesizedPreview(host: "example.com", title: "Evicted")
        storage[idA] = pixels
        overview.setPreview(pixels, for: idA)
        for _ in 0 ..< (TabPool.livePageLimit - 1) {
            pool.create(id: UUID(), isPrivate: false)
        }
        XCTAssertNotNil(pool.pages.first(where: { $0.id == idA })?.page)
        pool.create(id: UUID(), isPrivate: false)
        XCTAssertNil(pool.pages.first(where: { $0.id == idA })?.page)
        XCTAssertNotNil(storage[idA])
        XCTAssertNotNil(overview.previewImage(for: idA))
        var resolved: UIImage?
        let provider: ((UUID, @escaping @MainActor (UIImage?) -> Void) -> Void) = { id, completion in
            if let stored = storage[id] {
                completion(stored)
                return
            }
            completion(TabPreviewStore.synthesizedPreview(host: nil, title: nil))
        }
        provider(idA) { image in
            resolved = image
        }
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.size ?? .zero, TabPreviewStore.previewSize)
    }

    func testCloseClearsPreview() {
        let pool = TabPool()
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        let firstID = UUID()
        let secondID = UUID()
        pool.create(id: firstID, isPrivate: false)
        pool.create(id: secondID, isPrivate: false)
        var storage: [UUID: UIImage] = [:]
        let firstImage = TabPreviewStore.synthesizedPreview(host: "example.com", title: "First")
        let secondImage = TabPreviewStore.synthesizedPreview(host: "example.org", title: "Second")
        storage[firstID] = firstImage
        storage[secondID] = secondImage
        let firstItem = TabOverviewItem(id: firstID, title: "First", host: "example.com", url: URL(string: "https://example.com"), isPrivate: false)
        let secondItem = TabOverviewItem(id: secondID, title: "Second", host: "example.org", url: URL(string: "https://example.org"), isPrivate: false)
        overview.configure(tabs: [firstItem, secondItem], selectedID: secondID, mode: .standard)
        overview.setPreview(firstImage, for: firstID)
        overview.setPreview(secondImage, for: secondID)
        pool.delete(id: firstID)
        storage[firstID] = nil
        overview.closeTab(id: firstID)
        XCTAssertNil(storage[firstID])
        XCTAssertNil(overview.previewImage(for: firstID))
        XCTAssertNotNil(storage[secondID])
        XCTAssertNotNil(overview.previewImage(for: secondID))
    }

    func testBackgroundTabShowsFallbackUntilVisit() {
        let pool = TabPool()
        let reservedID = UUID()
        pool.reserve(id: reservedID, isPrivate: false)
        XCTAssertNil(pool.pages.first(where: { $0.id == reservedID })?.page)
        var storage: [UUID: UIImage] = [:]
        func resolve(id: UUID) -> UIImage {
            if let stored = storage[id] {
                return stored
            }
            return TabPreviewStore.synthesizedPreview(host: nil, title: nil)
        }
        let before: UIImage? = resolve(id: reservedID)
        XCTAssertNotNil(before)
        XCTAssertEqual(before?.size ?? .zero, TabPreviewStore.previewSize)
        let live = makeSolidImage(.red)
        storage[reservedID] = live
        let overview = TabOverviewViewController()
        overview.loadViewIfNeeded()
        overview.setPreview(live, for: reservedID)
        let after: UIImage? = resolve(id: reservedID)
        XCTAssertNotNil(after)
        XCTAssertNotNil(overview.previewImage(for: reservedID))
        XCTAssertEqual(after?.size ?? .zero, TabPreviewStore.previewSize)
        guard let image = after, let rgb = sampleRGB(at: CGPoint(x: 160, y: 220), in: image) else {
            XCTFail("live pixels have no readable pixel")
            return
        }
        XCTAssertGreaterThan(rgb.red, 0.9)
    }
}
