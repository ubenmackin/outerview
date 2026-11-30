// TabOverview — Deterministic fallback preview synthesis.

import UIKit

@MainActor
final class TabPreviewStore {
    nonisolated static let previewSize = CGSize(width: 320, height: 440)

    /// Disk location for one tab's persisted preview, namespaced by tab ID.
    nonisolated static func diskURL(for id: UUID) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("tabPreviews", isDirectory: true)
            .appendingPathComponent(id.uuidString + ".jpg")
    }

    nonisolated static func loadFromDisk(for id: UUID) -> UIImage? {
        let url = diskURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// Private tabs never touch disk: callers skip save plus load for private ids,
    /// so incognito pixels stay memory-only and never reach the file system.
    nonisolated static func saveToDisk(_ image: UIImage, for id: UUID) {
        guard let data = image.jpegData(compressionQuality: 0.8) else { return }
        let url = diskURL(for: id)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            return
        }
    }

    /// Private tabs never touch disk, so deleting a private id is a no-op;
    /// missing files simply have nothing to remove.
    nonisolated static func deleteFromDisk(for id: UUID) {
        do {
            try FileManager.default.removeItem(at: diskURL(for: id))
        } catch {
            return
        }
    }

    /// Launch sweep drops orphaned files whose ids left the strip.
    /// Private tabs never touch disk, so only live standard ids need keeping.
    nonisolated static func purgeOrphans(keeping liveIDs: Set<UUID>) {
        let base = diskURL(for: UUID()).deletingLastPathComponent()
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(
                at: base, includingPropertiesForKeys: nil
            )
        } catch {
            return
        }
        for file in files where file.pathExtension.lowercased() == "jpg" {
            let stem = file.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: stem), liveIDs.contains(id) else {
                do {
                    try FileManager.default.removeItem(at: file)
                } catch {
                    continue
                }
                continue
            }
        }
    }

    /// Evicted tabs have no pixels to capture, so the fallback mirrors
    /// the Start Page layout to keep the grid recognizable without placeholders.
    nonisolated static func synthesizedPreview(host: String?, title: String?) -> UIImage {
        let trimmed = host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return startPagePreview()
        }
        return documentPreview(host: trimmed, title: title)
    }

    private nonisolated static func startPagePreview() -> UIImage {
        let size = previewSize
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1.0).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            let headerAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16, weight: .bold),
                .foregroundColor: UIColor(white: 0.15, alpha: 1.0)
            ]
            ("Favorites" as NSString).draw(at: CGPoint(x: 16, y: 24), withAttributes: headerAttr)
            let colors: [UIColor] = [
                UIColor(white: 0.2, alpha: 1.0),
                UIColor(red: 0.96, green: 0.35, blue: 0.22, alpha: 1.0),
                UIColor(red: 0.14, green: 0.16, blue: 0.18, alpha: 1.0),
                UIColor(red: 0.88, green: 0.35, blue: 0.2, alpha: 1.0),
                UIColor(white: 0.1, alpha: 1.0),
                UIColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1.0)
            ]
            for index in 0 ..< 6 {
                let col = CGFloat(index % 3)
                let row = CGFloat(index / 3)
                let tileRect = CGRect(x: 16 + col * 94 + 16, y: 54 + row * 84, width: 52, height: 52)
                let path = UIBezierPath(roundedRect: tileRect, cornerRadius: 12)
                colors[index].setFill()
                path.fill()
            }
            ("Recently Visited" as NSString).draw(at: CGPoint(x: 16, y: 240), withAttributes: headerAttr)
            let rowAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: UIColor(white: 0.25, alpha: 1.0)
            ]
            let titles = ["Start Page", "Favorites", "Recent visits", "Suggested sites"]
            for index in 0 ..< 4 {
                let rowRect = CGRect(x: 16, y: 274 + CGFloat(index * 36), width: size.width - 32, height: 28)
                let path = UIBezierPath(roundedRect: rowRect, cornerRadius: 6)
                UIColor.white.setFill()
                path.fill()
                (titles[index] as NSString).draw(at: CGPoint(x: 28, y: rowRect.minY + 6), withAttributes: rowAttr)
            }
        }
    }

    private nonisolated static func documentPreview(host: String, title: String?) -> UIImage {
        let size = previewSize
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            var hash = 0
            for scalar in host.lowercased().unicodeScalars {
                hash = (hash &* 31) &+ Int(scalar.value)
            }
            let hue = Double(UInt(bitPattern: hash) % 360) / 360.0
            UIColor(hue: hue, saturation: 0.25, brightness: 0.94, alpha: 1.0).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: size.width, height: 36))
            let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let display = trimmedTitle.isEmpty ? host : String(trimmedTitle.prefix(40))
            let titleAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 15, weight: .bold),
                .foregroundColor: UIColor(white: 0.12, alpha: 1.0)
            ]
            (display as NSString).draw(at: CGPoint(x: 16, y: 48), withAttributes: titleAttr)
            UIColor(white: 0.88, alpha: 1.0).setFill()
            for index in 0 ..< 12 {
                let lineY = 84 + CGFloat(index * 28)
                let width = index % 4 == 3 ? size.width - 120 : size.width - 32
                UIRectFill(CGRect(x: 16, y: lineY, width: width, height: 6))
            }
        }
    }
}
