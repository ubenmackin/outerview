// URLHandling — Favicon cache key, fallback, disk persistence, and privacy tests.

@testable import OuterView
import UIKit
import XCTest

/// Reference-type probe tracking remote-loader invocations on the main actor.
@MainActor
private final class FaviconLoaderProbe {
    private(set) var callCount = 0
    var handler: @MainActor (String) async -> UIImage?

    init(handler: @escaping @MainActor (String) async -> UIImage?) {
        self.handler = handler
    }

    func load(host: String) async -> UIImage? {
        callCount += 1
        return await handler(host)
    }
}

@MainActor
final class FaviconServiceTests: XCTestCase {
    private struct PixelColor {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
    }

    private func makeTemporaryCacheDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ov-favicon-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func makeService(cacheDirectory: URL, probe: FaviconLoaderProbe) -> FaviconService {
        FaviconService(cacheDirectory: cacheDirectory, remoteLoader: { host in
            await probe.load(host: host)
        })
    }

    private func makeMarkerImage() -> UIImage {
        let size = CGSize(width: 64, height: 64)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func centerPixel(of image: UIImage) -> PixelColor? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        let px = width / 2
        let pyTop = height / 2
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
        let drawRect = CGRect(
            x: -CGFloat(px),
            y: -CGFloat(height - pyTop - 1),
            width: CGFloat(width),
            height: CGFloat(height)
        )
        context.draw(cgImage, in: drawRect)
        return PixelColor(
            red: CGFloat(pixel[0]) / 255.0,
            green: CGFloat(pixel[1]) / 255.0,
            blue: CGFloat(pixel[2]) / 255.0
        )
    }

    private func isMarkerRed(_ color: PixelColor?) -> Bool {
        guard let color else { return false }
        return color.red > 0.85 && color.green < 0.15 && color.blue < 0.15
    }

    func testMonogramGeneration() {
        let service = FaviconService.shared
        let image = service.generateMonogram(for: "apple.com", size: 88)
        XCTAssertEqual(image.size.width, 88)
        XCTAssertEqual(image.size.height, 88)
    }

    func testLookalikeHostsNeverGetBrandFavicon() {
        let service = FaviconService.shared
        XCTAssertNil(service.brandFavicon(for: "awww.pple.com"))
        XCTAssertNil(service.brandFavicon(for: "ghwww.ithub.com"))
        XCTAssertNil(service.brandFavicon(for: "wikiwww.pedia.org"))
        XCTAssertNil(service.brandFavicon(for: "notapple.com"))
        XCTAssertNotNil(service.brandFavicon(for: "apple.com"))
        XCTAssertNotNil(service.brandFavicon(for: "www.apple.com"))
        XCTAssertNotNil(service.brandFavicon(for: "WWW.GitHub.com"))
    }

    func testCachedFaviconOrMonogramReturnsImmediately() throws {
        let service = FaviconService.shared
        let url = try XCTUnwrap(URL(string: "https://apple.com"))
        let image = service.cachedFaviconOrMonogram(for: url, size: 76)
        XCTAssertEqual(image.size.width, 76)
        XCTAssertEqual(image.size.height, 76)
    }

    func testCachedFaviconOrMonogramWithHostlessURLReturnsMonogram() throws {
        let service = FaviconService.shared
        let url = try XCTUnwrap(URL(string: "about:blank"))
        let image = service.cachedFaviconOrMonogram(for: url, size: 44)
        XCTAssertEqual(image.size.width, 44)
        XCTAssertEqual(image.size.height, 44)
    }

    func testCacheKeyNormalizesHost() throws {
        let uppercaseWWW = try XCTUnwrap(URL(string: "https://WWW.Example.com/one"))
        let bare = try XCTUnwrap(URL(string: "https://example.com/two"))
        let subdomain = try XCTUnwrap(URL(string: "https://blog.example.com/x"))
        let hostless = try XCTUnwrap(URL(string: "about:blank"))

        XCTAssertEqual(FaviconService.cacheKey(for: uppercaseWWW), "example.com")
        XCTAssertEqual(FaviconService.cacheKey(for: bare), "example.com")
        XCTAssertEqual(FaviconService.cacheKey(for: subdomain), "blog.example.com")
        XCTAssertEqual(FaviconService.cacheKey(for: hostless), "about:blank")
    }

    func testMonogramFallbackIsNotCachedAndRetries() async throws {
        let directory = try makeTemporaryCacheDirectory()
        let marker = makeMarkerImage()
        let probe = FaviconLoaderProbe { _ in nil }
        let service = makeService(cacheDirectory: directory, probe: probe)
        let url = try XCTUnwrap(URL(string: "https://fallback-\(UUID().uuidString.lowercased()).test/one"))

        let first = await service.favicon(for: url, size: 64)
        XCTAssertEqual(probe.callCount, 1)
        XCTAssertFalse(isMarkerRed(centerPixel(of: first)))

        probe.handler = { _ in marker }
        let second = await service.favicon(for: url, size: 64)
        XCTAssertEqual(probe.callCount, 2)
        XCTAssertTrue(isMarkerRed(centerPixel(of: second)))

        let sync = service.cachedFaviconOrMonogram(for: url, size: 64)
        XCTAssertTrue(isMarkerRed(centerPixel(of: sync)))
    }

    func testMemoryCacheReusesFetchedImageAcrossSameHostURLs() async throws {
        let directory = try makeTemporaryCacheDirectory()
        let marker = makeMarkerImage()
        let probe = FaviconLoaderProbe { _ in marker }
        let service = makeService(cacheDirectory: directory, probe: probe)
        let host = "memory-\(UUID().uuidString.lowercased()).test"
        let one = try XCTUnwrap(URL(string: "https://www.\(host)/one"))
        let two = try XCTUnwrap(URL(string: "https://\(host)/two"))
        let three = try XCTUnwrap(URL(string: "https://www.\(host)/three"))

        let first = await service.favicon(for: one, size: 64)
        let second = await service.favicon(for: two, size: 64)
        let sync = service.cachedFaviconOrMonogram(for: three, size: 64)

        XCTAssertTrue(isMarkerRed(centerPixel(of: first)))
        XCTAssertTrue(isMarkerRed(centerPixel(of: second)))
        XCTAssertTrue(isMarkerRed(centerPixel(of: sync)))
        XCTAssertEqual(probe.callCount, 1)
    }

    func testDiskCacheSeedsNewServiceInstance() async throws {
        let directory = try makeTemporaryCacheDirectory()
        let marker = makeMarkerImage()
        let host = "disk-\(UUID().uuidString.lowercased()).test"
        let firstURL = try XCTUnwrap(URL(string: "https://\(host)/one"))
        let secondURL = try XCTUnwrap(URL(string: "https://\(host)/two"))

        let probeA = FaviconLoaderProbe { _ in marker }
        let serviceA = makeService(cacheDirectory: directory, probe: probeA)
        let fetched = await serviceA.favicon(for: firstURL, size: 64)
        XCTAssertTrue(isMarkerRed(centerPixel(of: fetched)))
        XCTAssertEqual(probeA.callCount, 1)

        let probeB = FaviconLoaderProbe { _ in
            XCTFail("Disk cache should satisfy the second service without a remote fetch")
            return nil
        }
        let serviceB = makeService(cacheDirectory: directory, probe: probeB)
        let fromDisk = await serviceB.favicon(for: secondURL, size: 64)
        XCTAssertTrue(isMarkerRed(centerPixel(of: fromDisk)))
        XCTAssertEqual(probeB.callCount, 0)
    }

    func testPrivateFaviconStaysIsolatedFromRemoteAndSharedCache() async throws {
        let directory = try makeTemporaryCacheDirectory()
        let marker = makeMarkerImage()
        let probe = FaviconLoaderProbe { _ in marker }
        let service = makeService(cacheDirectory: directory, probe: probe)
        let host = "private-\(UUID().uuidString.lowercased()).test"
        let standardURL = try XCTUnwrap(URL(string: "https://www.\(host)/standard"))
        let privateBareURL = try XCTUnwrap(URL(string: "https://\(host)/private"))
        let privateWWWURL = try XCTUnwrap(URL(string: "https://www.\(host)/private-two"))

        let standard = await service.favicon(for: standardURL, size: 64)
        XCTAssertTrue(isMarkerRed(centerPixel(of: standard)))
        XCTAssertEqual(probe.callCount, 1)

        let privateAsync = await service.favicon(for: privateBareURL, size: 64, isPrivate: true)
        let privateSync = service.cachedFaviconOrMonogram(for: privateWWWURL, size: 64, isPrivate: true)
        XCTAssertFalse(isMarkerRed(centerPixel(of: privateAsync)))
        XCTAssertFalse(isMarkerRed(centerPixel(of: privateSync)))
        XCTAssertEqual(probe.callCount, 1)

        let standardSync = service.cachedFaviconOrMonogram(for: privateBareURL, size: 64)
        XCTAssertTrue(isMarkerRed(centerPixel(of: standardSync)))
    }
}
