import CoreGraphics
import CoreImage
import Foundation
import UIKit

enum WatermarkAssetStore {
    private static let cachedDirectoryURL: URL = {
        let root = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("Watermarks", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }()

    private static let logoCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 16
        cache.totalCostLimit = 32 * 1024 * 1024
        _ = memoryWarningObserver
        return cache
    }()

    private static let memoryWarningObserver: NSObjectProtocol = {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            logoCache.removeAllObjects()
            WatermarkRenderer.invalidateOverlayCache()
        }
    }()

    static var directoryURL: URL {
        cachedDirectoryURL
    }

    static func listLogos() -> [String] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter { ["png", "heic", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .map(\.lastPathComponent)
            .sorted()
    }

    static func logoURL(named filename: String) -> URL? {
        guard !filename.isEmpty else { return nil }
        let safe = (filename as NSString).lastPathComponent
        let url = directoryURL.appendingPathComponent(safe)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func cachedLogo(named filename: String) -> UIImage? {
        guard !filename.isEmpty else { return nil }
        let safe = (filename as NSString).lastPathComponent
        let key = safe as NSString
        if let cached = logoCache.object(forKey: key) {
            return cached
        }
        guard let url = logoURL(named: safe),
              let image = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height }
            ?? Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        logoCache.setObject(image, forKey: key, cost: max(1, cost))
        return image
    }

    static func invalidateCache(named filename: String? = nil) {
        if let filename {
            let safe = (filename as NSString).lastPathComponent
            logoCache.removeObject(forKey: safe as NSString)
        } else {
            logoCache.removeAllObjects()
        }
        WatermarkRenderer.invalidateOverlayCache()
    }

    @discardableResult
    static func importLogo(from sourceURL: URL, preferredName: String? = nil) throws -> String {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let safeBase = ((preferredName?.isEmpty == false ? preferredName! : sourceURL.lastPathComponent) as NSString).lastPathComponent
        let dest = LocalStore.unique(directoryURL.appendingPathComponent(safeBase))
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        invalidateCache(named: dest.lastPathComponent)
        return dest.lastPathComponent
    }

    static func deleteLogo(named filename: String) {
        guard let url = logoURL(named: filename) else { return }
        try? FileManager.default.removeItem(at: url)
        invalidateCache(named: filename)
    }
}

enum WatermarkRenderer {
    private final class CachedOverlay: NSObject {
        let cgImage: CGImage
        init(_ cgImage: CGImage) {
            self.cgImage = cgImage
        }
    }

    private static let overlayCache: NSCache<NSString, CachedOverlay> = {
        let cache = NSCache<NSString, CachedOverlay>()
        cache.countLimit = 32
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    static func invalidateOverlayCache() {
        overlayCache.removeAllObjects()
    }

    static func apply(_ config: WorkflowWatermarkConfig, to image: CIImage) -> CIImage {
        let trimmedText = config.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let logoName = config.logoAssetName
        let logoImage: UIImage? = logoName.flatMap { WatermarkAssetStore.cachedLogo(named: $0) }
        guard !trimmedText.isEmpty || logoImage != nil else {
            return image
        }

        let extent = image.extent
        let width = extent.width
        let height = extent.height
        guard width > 4, height > 4 else { return image }

        let opacity = CGFloat(min(max(config.opacity, 0.05), 1.0))
        let scaleFraction = CGFloat(min(max(config.scalePercent, 5), 60)) / 100.0
        let marginFraction = CGFloat(min(max(config.marginPercent, 0.5), 15)) / 100.0
        let margin = min(width, height) * marginFraction

        let overlayKey = "\(trimmedText)|\(logoName ?? "")|\(Int(width.rounded()))x\(Int(height.rounded()))|\(Int((scaleFraction * 1000).rounded()))|\(config.useLightText ? 1 : 0)|\(config.dropShadow ? 1 : 0)|\(Int((opacity * 1000).rounded()))" as NSString

        let overlayImage: CGImage?
        if let cached = overlayCache.object(forKey: overlayKey) {
            overlayImage = cached.cgImage
        } else if let rendered = renderOverlayCGImage(
            text: trimmedText,
            logo: logoImage,
            targetWidth: width,
            targetHeight: height,
            scaleFraction: scaleFraction,
            useLightText: config.useLightText,
            dropShadow: config.dropShadow,
            opacity: opacity
        ) {
            let cost = max(1, rendered.bytesPerRow * rendered.height)
            overlayCache.setObject(CachedOverlay(rendered), forKey: overlayKey, cost: cost)
            overlayImage = rendered
        } else {
            overlayImage = nil
        }

        guard let overlayImage else { return image }

        let overlayCI = CIImage(cgImage: overlayImage)
        let ow = overlayCI.extent.width
        let oh = overlayCI.extent.height

        let originX: CGFloat
        let originY: CGFloat
        switch config.position {
        case .topLeft:
            originX = extent.minX + margin
            originY = extent.maxY - margin - oh
        case .topRight:
            originX = extent.maxX - margin - ow
            originY = extent.maxY - margin - oh
        case .bottomLeft:
            originX = extent.minX + margin
            originY = extent.minY + margin
        case .bottomRight:
            originX = extent.maxX - margin - ow
            originY = extent.minY + margin
        case .center:
            originX = extent.midX - ow / 2
            originY = extent.midY - oh / 2
        }

        let positioned = overlayCI.transformed(by: CGAffineTransform(translationX: originX, y: originY))
        return positioned.composited(over: image).cropped(to: extent)
    }

    private static func renderOverlayCGImage(
        text: String,
        logo: UIImage?,
        targetWidth: CGFloat,
        targetHeight: CGFloat,
        scaleFraction: CGFloat,
        useLightText: Bool,
        dropShadow: Bool,
        opacity: CGFloat
    ) -> CGImage? {
        let baseDimension = min(targetWidth, targetHeight) * scaleFraction
        let fontSize = max(14, baseDimension * 0.24)
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let foregroundColor = useLightText
            ? UIColor.white.withAlphaComponent(opacity)
            : UIColor.black.withAlphaComponent(opacity)

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: foregroundColor
        ]
        if dropShadow {
            let shadow = NSShadow()
            shadow.shadowColor = (useLightText ? UIColor.black : UIColor.white).withAlphaComponent(0.65 * opacity)
            shadow.shadowBlurRadius = max(2, fontSize * 0.14)
            shadow.shadowOffset = CGSize(width: 0, height: max(1, fontSize * 0.06))
            attrs[.shadow] = shadow
        }

        let attributed = NSAttributedString(string: text, attributes: attrs)
        let textBounds = text.isEmpty ? .zero : attributed.boundingRect(
            with: CGSize(width: targetWidth * 0.85, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )

        let logoSize: CGSize
        if let logo, logo.size.height > 0 {
            let maxLogoHeight = max(24, baseDimension * 0.85)
            let aspect = logo.size.width / logo.size.height
            logoSize = CGSize(width: maxLogoHeight * aspect, height: maxLogoHeight)
        } else {
            logoSize = .zero
        }

        let spacing: CGFloat = (logoSize.width > 0 && !text.isEmpty) ? max(8, fontSize * 0.4) : 0
        let padding = max(6, fontSize * 0.25)
        let canvasWidth = ceil(max(1, logoSize.width + spacing + textBounds.width + padding * 2))
        let canvasHeight = ceil(max(1, max(logoSize.height, textBounds.height) + padding * 2))

        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        rendererFormat.opaque = false
        rendererFormat.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: canvasWidth, height: canvasHeight),
            format: rendererFormat
        )
        let rendered = renderer.image { ctx in
            var x = padding
            if let logo, logoSize.width > 0 {
                let y = (canvasHeight - logoSize.height) / 2
                ctx.cgContext.saveGState()
                ctx.cgContext.setAlpha(opacity)
                logo.draw(in: CGRect(x: x, y: y, width: logoSize.width, height: logoSize.height))
                ctx.cgContext.restoreGState()
                x += logoSize.width + spacing
            }
            if !text.isEmpty {
                let y = (canvasHeight - textBounds.height) / 2
                attributed.draw(in: CGRect(x: x, y: y, width: textBounds.width + 2, height: textBounds.height + 2))
            }
        }
        return rendered.cgImage
    }
}
