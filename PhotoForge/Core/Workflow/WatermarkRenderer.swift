import CoreGraphics
import CoreImage
import Foundation
import UIKit

enum WatermarkAssetStore {
    static var directoryURL: URL {
        let root = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("Watermarks", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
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

    @discardableResult
    static func importLogo(from sourceURL: URL, preferredName: String? = nil) throws -> String {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let safeBase = ((preferredName?.isEmpty == false ? preferredName! : sourceURL.lastPathComponent) as NSString).lastPathComponent
        let dest = LocalStore.unique(directoryURL.appendingPathComponent(safeBase))
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return dest.lastPathComponent
    }

    static func deleteLogo(named filename: String) {
        guard let url = logoURL(named: filename) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

enum WatermarkRenderer {
    static func apply(_ config: WorkflowWatermarkConfig, to image: CIImage) -> CIImage {
        let trimmedText = config.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let logoImage: UIImage? = config.logoAssetName.flatMap { name in
            guard let url = WatermarkAssetStore.logoURL(named: name) else { return nil }
            return UIImage(contentsOfFile: url.path)
        }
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

        let overlayImage = renderOverlayCGImage(
            text: trimmedText,
            logo: logoImage,
            targetWidth: width,
            targetHeight: height,
            scaleFraction: scaleFraction,
            useLightText: config.useLightText,
            dropShadow: config.dropShadow,
            opacity: opacity
        )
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
