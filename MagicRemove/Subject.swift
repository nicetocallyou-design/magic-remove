import UIKit
import Vision
import CoreImage

enum ImageLoader {
    /// Upright, 8-bit copy of the photo, at most `maxSide` pixels on the long edge.
    static func normalized(_ image: UIImage, maxSide: CGFloat = 4096) -> CGImage? {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let k = min(1, maxSide / max(pixels.width, pixels.height))
        let size = CGSize(width: (pixels.width * k).rounded(), height: (pixels.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    static func resized(_ cg: CGImage, maxSide: CGFloat) -> CGImage {
        normalized(UIImage(cgImage: cg), maxSide: maxSide) ?? cg
    }
}

/// Subjects found by Apple's on-device model.
final class SubjectSegmentation {
    private let handler: VNImageRequestHandler
    private let observation: VNInstanceMaskObservation

    var instances: IndexSet { observation.allInstances }

    init?(image: CGImage) {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
        self.handler = handler
        self.observation = observation
    }

    /// Full-resolution grayscale mask of the chosen subjects.
    func mask(for chosen: IndexSet) -> CGImage? {
        guard !chosen.isEmpty,
              let buffer = try? observation.generateScaledMaskForImage(forInstances: chosen, from: handler) else { return nil }
        let image = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        return Renderer.maskContext.createCGImage(image, from: image.extent, format: .L8,
                                                  colorSpace: CGColorSpaceCreateDeviceGray())
    }

    /// Subject number at a point given in 0...1 coordinates from the top-left, or nil for background.
    func instance(at point: CGPoint) -> Int? {
        let buffer = observation.instanceMask
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let x = Int(point.x * CGFloat(w)), y = Int(point.y * CGFloat(h))
        guard x >= 0, y >= 0, x < w, y < h else { return nil }
        let value = base.load(fromByteOffset: y * CVPixelBufferGetBytesPerRow(buffer) + x, as: UInt8.self)
        return value == 0 ? nil : Int(value)
    }
}

/// Editable grayscale mask: white keeps the pixel, black removes it.
final class MaskBitmap {
    let width: Int
    let height: Int
    private let context: CGContext

    init?(width: Int, height: Int, image: CGImage?) {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        self.width = width
        self.height = height
        self.context = context
        load(image)
    }

    /// Replaces the whole mask. A nil image keeps everything.
    func load(_ image: CGImage?) {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.saveGState()
        context.setBlendMode(.copy)
        if let image = image {
            context.draw(image, in: rect)
        } else {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(rect)
        }
        context.restoreGState()
    }

    func invert() {
        context.saveGState()
        context.setBlendMode(.difference)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
    }

    /// Paints a soft stroke. Points use Core Image coordinates (origin bottom-left).
    func paint(from a: CGPoint, to b: CGPoint, radius: CGFloat, hardness: CGFloat, keep: Bool) {
        let v: CGFloat = keep ? 1 : 0
        let space = CGColorSpaceCreateDeviceGray()
        let components: [CGFloat] = [v, 1, v, 1, v, 0]
        let locations: [CGFloat] = [0, min(max(hardness, 0), 0.98), 1]
        guard let gradient = CGGradient(colorSpace: space, colorComponents: components,
                                        locations: locations, count: 3) else { return }
        let distance = hypot(b.x - a.x, b.y - a.y)
        let steps = max(1, Int(distance / max(radius * 0.2, 1)))
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            context.drawRadialGradient(gradient, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
        }
    }

    func image() -> CGImage? { context.makeImage() }

    /// Bounding box of the kept area in Core Image coordinates.
    func bounds() -> CGRect {
        guard let data = context.data else { return .zero }
        let row = context.bytesPerRow
        let bytes = data.bindMemory(to: UInt8.self, capacity: row * height)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where bytes[y * row + x] > 100 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return .zero }
        // The first row in memory is the top of the image.
        return CGRect(x: minX, y: height - 1 - maxY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}
