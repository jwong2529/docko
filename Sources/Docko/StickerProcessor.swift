import AppKit
import CoreImage
import Vision

enum StickerProcessorError: LocalizedError {
    case invalidImage
    case noSubjectFound

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "Could not read the selected image."
        case .noSubjectFound:
            return "No foreground subject was detected in this image."
        }
    }
}

struct StickerProcessor {
    static func makeSticker(from image: NSImage) async throws -> NSImage {
        guard let cgImage = cgImage(from: image) else {
            throw StickerProcessorError.invalidImage
        }
        return try await makeSticker(from: cgImage)
    }

    static func makeSticker(from url: URL) async throws -> NSImage {
        guard let image = NSImage(contentsOf: url),
              let cgImage = cgImage(from: image) else {
            throw StickerProcessorError.invalidImage
        }
        return try await makeSticker(from: cgImage)
    }

    static func makeSticker(from cgImage: CGImage) async throws -> NSImage {
        if hasMeaningfulTransparency(cgImage) {
            return squarePaddedImage(from: cgImage)
        }

        let liftedCGImage = try await Task.detached(priority: .userInitiated) {
            try liftForegroundSubject(from: cgImage)
        }.value

        return squarePaddedImage(from: liftedCGImage)
    }

    private static func liftForegroundSubject(from cgImage: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw StickerProcessorError.noSubjectFound
        }

        let pixelBuffer = try result.generateMaskedImage(
            ofInstances: result.allInstances,
            from: handler,
            croppedToInstancesExtent: true
        )

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let context = CIContext(options: nil)
        guard let outputCGImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            throw StickerProcessorError.invalidImage
        }
        return outputCGImage
    }

    private static func cgImage(from nsImage: NSImage) -> CGImage? {
        var rect = NSRect(origin: .zero, size: nsImage.size)
        return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func hasMeaningfulTransparency(_ cgImage: CGImage) -> Bool {
        let alphaInfo = cgImage.alphaInfo
        let hasAlphaChannel = alphaInfo == .first ||
            alphaInfo == .last ||
            alphaInfo == .premultipliedFirst ||
            alphaInfo == .premultipliedLast
        guard hasAlphaChannel else { return false }

        let sampleSize = 32
        guard let context = CGContext(
            data: nil,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
        guard let data = context.data else { return false }
        let ptr = data.bindMemory(to: UInt8.self, capacity: sampleSize * sampleSize * 4)

        var transparentPixels = 0
        let totalPixels = sampleSize * sampleSize
        for i in 0..<totalPixels {
            let alpha = ptr[i * 4 + 3]
            if alpha < 245 {
                transparentPixels += 1
            }
        }

        return transparentPixels > (totalPixels / 20)
    }

    private static func squarePaddedImage(from cgImage: CGImage, targetSize: CGFloat = 512) -> NSImage {
        let sourceWidth = CGFloat(cgImage.width)
        let sourceHeight = CGFloat(cgImage.height)
        let paddingRatio: CGFloat = 0.08
        let usableSize = targetSize * (1 - paddingRatio * 2)
        let scale = min(usableSize / sourceWidth, usableSize / sourceHeight)

        let drawWidth = sourceWidth * scale
        let drawHeight = sourceHeight * scale
        let drawX = (targetSize - drawWidth) / 2
        let drawY = (targetSize - drawHeight) / 2

        let finalImage = NSImage(size: NSSize(width: targetSize, height: targetSize))
        finalImage.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        let sourceImage = NSImage(cgImage: cgImage, size: NSSize(width: sourceWidth, height: sourceHeight))
        sourceImage.draw(
            in: NSRect(x: drawX, y: drawY, width: drawWidth, height: drawHeight),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        finalImage.unlockFocus()
        return finalImage
    }
}
