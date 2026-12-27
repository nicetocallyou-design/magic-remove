import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import SwiftUI

// MARK: - Style

enum BackgroundKind: String, CaseIterable, Identifiable {
    case transparent, color, gradient, studio, blur, photo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .transparent: return "Transparan"
        case .color: return "Warna"
        case .gradient: return "Gradasi"
        case .studio: return "Studio"
        case .blur: return "Buram asli"
        case .photo: return "Foto lain"
        }
    }
}

enum ShadowKind: String, CaseIterable, Identifiable {
    case none, soft, floor, float, drop
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Tanpa"
        case .soft: return "Studio lembut"
        case .floor: return "Lantai"
        case .float: return "Melayang"
        case .drop: return "Jatuh"
        }
    }
    var symbol: String {
        switch self {
        case .none: return "circle.slash"
        case .soft: return "light.max"
        case .floor: return "sun.haze"
        case .float: return "arrow.up.and.down.circle"
        case .drop: return "square.on.square"
        }
    }
}

enum CanvasRatio: String, CaseIterable, Identifiable {
    case original = "Asli", subject = "Pas objek", square = "1:1", portrait = "4:5", story = "9:16", wide = "16:9"
    var id: String { rawValue }
    var value: CGFloat? {
        switch self {
        case .square: return 1
        case .portrait: return 4.0 / 5.0
        case .story: return 9.0 / 16.0
        case .wide: return 16.0 / 9.0
        default: return nil
        }
    }
}

struct EditStyle {
    var smooth: Double = 0.15
    var expand: Double = 0
    var feather: Double = 0.1

    var background: BackgroundKind = .transparent
    var color1 = Color.white
    var color2 = Color(red: 0.55, green: 0.67, blue: 0.95)
    var blur: Double = 0.4

    var shadow: ShadowKind = .none
    var shadowOpacity: Double = 0.55
    var shadowSoftness: Double = 0.5
    var lightAngle: Double = 30
    var shadowLength: Double = 0.35

    var outline: Double = 0
    var outlineColor = Color.white

    var ratio: CanvasRatio = .original
    var scale: Double = 1
    var offset: CGSize = .zero
    var flip = false
}

// MARK: - Renderer

enum Renderer {
    static let context = CIContext()
    static let maskContext = CIContext(options: [.workingColorSpace: NSNull()])

    struct Output {
        let image: CIImage
        /// Maps source coordinates to canvas coordinates (Core Image, origin bottom-left).
        let transform: CGAffineTransform
    }

    static func ciColor(_ color: Color, alpha: CGFloat = 1, shade: CGFloat = 0) -> CIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func adjust(_ v: CGFloat) -> CGFloat {
            let c = min(max(v, 0), 1)
            return shade >= 0 ? c + (1 - c) * shade : c * (1 + shade)
        }
        return CIColor(red: adjust(r), green: adjust(g), blue: adjust(b), alpha: alpha)
    }

    static func maskImage(_ cg: CGImage) -> CIImage {
        CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
    }

    static func refine(_ mask: CIImage, style: EditStyle) -> CIImage {
        let extent = mask.extent
        let unit = max(extent.width, extent.height) / 1000
        var m = mask
        if style.smooth > 0.001 {
            let soft = m.clampedToExtent().applyingGaussianBlur(sigma: style.smooth * 6 * unit)
            let contrast = CIFilter.colorControls()
            contrast.inputImage = soft
            contrast.contrast = 2.2
            m = (contrast.outputImage ?? soft).applyingFilter("CIColorClamp").cropped(to: extent)
        }
        if abs(style.expand) > 0.01 {
            let name = style.expand > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum"
            m = m.clampedToExtent()
                .applyingFilter(name, parameters: [kCIInputRadiusKey: abs(style.expand) * 8 * unit])
                .cropped(to: extent)
        }
        if style.feather > 0.001 {
            m = m.clampedToExtent().applyingGaussianBlur(sigma: style.feather * 6 * unit).cropped(to: extent)
        }
        return m
    }

    private static func fill(_ color: CIColor, mask: CIImage) -> CIImage {
        let solid = CIImage(color: color).cropped(to: mask.extent)
        return solid.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask
        ])
    }

    static func render(source: CIImage, mask rawMask: CIImage, bounds: CGRect,
                       style: EditStyle, backgroundPhoto: CIImage?) -> Output {
        let W = source.extent.width, H = source.extent.height
        let mask = refine(rawMask, style: style)

        // Canvas size and subject placement.
        var canvas = CGSize(width: W, height: H)
        var anchor = CGPoint(x: W / 2, y: H / 2)
        var fit: CGFloat = 1
        if style.ratio == .subject, bounds.width > 1, bounds.height > 1 {
            let pad = max(bounds.width, bounds.height) * 0.12
            canvas = CGSize(width: bounds.width + pad * 2, height: bounds.height + pad * 2)
            anchor = CGPoint(x: bounds.midX, y: bounds.midY)
        } else if let r = style.ratio.value {
            let long = max(W, H)
            canvas = r >= 1 ? CGSize(width: long, height: long / r) : CGSize(width: long * r, height: long)
            fit = min(canvas.width / W, canvas.height / H)
        }
        canvas = CGSize(width: canvas.width.rounded(), height: canvas.height.rounded())
        let canvasRect = CGRect(origin: .zero, size: canvas)
        let s = fit * CGFloat(style.scale)
        let transform = CGAffineTransform(translationX: canvas.width / 2 + style.offset.width * canvas.width,
                                          y: canvas.height / 2 - style.offset.height * canvas.height)
            .scaledBy(x: style.flip ? -s : s, y: s)
            .translatedBy(x: -anchor.x, y: -anchor.y)

        let cutout = source.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask
        ]).transformed(by: transform)
        let placedMask = mask.transformed(by: transform)
        let placedBounds = bounds.applying(transform)

        var result = background(style: style, rect: canvasRect, source: source, photo: backgroundPhoto)

        for layer in shadows(mask: placedMask, bounds: placedBounds, style: style) {
            result = layer.composited(over: result)
        }
        if style.outline > 0.001 {
            let unit = max(canvas.width, canvas.height) / 1000
            let grown = placedMask.composited(over: CIImage(color: .black).cropped(to: placedMask.extent.insetBy(dx: -60 * unit, dy: -60 * unit)))
                .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: style.outline * 25 * unit])
            result = fill(ciColor(style.outlineColor), mask: grown).composited(over: result)
        }
        result = cutout.composited(over: result).cropped(to: canvasRect)
        return Output(image: result, transform: transform)
    }

    private static func background(style: EditStyle, rect: CGRect, source: CIImage, photo: CIImage?) -> CIImage {
        func aspectFill(_ image: CIImage) -> CIImage {
            let k = max(rect.width / image.extent.width, rect.height / image.extent.height)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
            let moved = scaled.transformed(by: CGAffineTransform(translationX: rect.midX - scaled.extent.midX,
                                                                 y: rect.midY - scaled.extent.midY))
            return moved.cropped(to: rect)
        }
        switch style.background {
        case .transparent:
            return CIImage.empty()
        case .color:
            return CIImage(color: ciColor(style.color1)).cropped(to: rect)
        case .gradient:
            let g = CIFilter.linearGradient()
            g.point0 = CGPoint(x: rect.midX, y: rect.maxY)
            g.point1 = CGPoint(x: rect.midX, y: rect.minY)
            g.color0 = ciColor(style.color1)
            g.color1 = ciColor(style.color2)
            return (g.outputImage ?? CIImage.empty()).cropped(to: rect)
        case .studio:
            // Seamless paper backdrop: a soft key light behind the subject that falls off to the corners.
            let g = CIFilter.radialGradient()
            g.center = CGPoint(x: rect.midX, y: rect.height * 0.62)
            g.radius0 = Float(min(rect.width, rect.height) * 0.08)
            g.radius1 = Float(max(rect.width, rect.height) * 0.85)
            g.color0 = ciColor(style.color1, shade: 0.35)
            g.color1 = ciColor(style.color1, shade: -0.22)
            return (g.outputImage ?? CIImage.empty()).cropped(to: rect)
        case .blur:
            let filled = aspectFill(source)
            return filled.clampedToExtent()
                .applyingGaussianBlur(sigma: style.blur * Double(max(rect.width, rect.height)) / 40)
                .cropped(to: rect)
        case .photo:
            guard let photo = photo else { return CIImage(color: ciColor(style.color1)).cropped(to: rect) }
            return aspectFill(photo)
        }
    }

    /// Elliptical soft spot used for contact and floating shadows.
    private static func ellipse(center: CGPoint, width: CGFloat, height: CGFloat, alpha: Double) -> CIImage {
        let radius = max(width / 2, 1)
        let g = CIFilter.radialGradient()
        g.center = .zero
        g.radius0 = 0
        g.radius1 = Float(radius)
        g.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: CGFloat(alpha))
        g.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        let squash = CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: 1, y: max(height, 1) / (radius * 2))
        return (g.outputImage ?? CIImage.empty())
            .cropped(to: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            .transformed(by: squash)
    }

    /// Shadow layers ordered from the back to the front.
    private static func shadows(mask: CIImage, bounds b: CGRect, style: EditStyle) -> [CIImage] {
        guard style.shadow != .none, b.width > 1, b.height > 1 else { return [] }
        let a = style.shadowOpacity
        let soft = style.shadowSoftness
        let angle = style.lightAngle * .pi / 180
        let base = b.minY
        func silhouette(_ alpha: Double) -> CIImage {
            fill(CIColor(red: 0, green: 0, blue: 0, alpha: CGFloat(min(max(alpha, 0), 1))), mask: mask)
        }
        /// The silhouette pressed flat against the ground line: a tight shadow where the object touches.
        func contact(_ alpha: Double) -> CIImage {
            let flat = CGAffineTransform(a: 1, b: 0, c: 0, d: 0.07, tx: 0, ty: base * 0.93)
            return silhouette(alpha).transformed(by: flat)
                .applyingGaussianBlur(sigma: Double(b.width) * (0.006 + soft * 0.018))
        }

        switch style.shadow {
        case .none:
            return []
        case .soft:
            let shift = CGFloat(sin(angle)) * b.width * 0.12
            let ambient = ellipse(center: CGPoint(x: b.midX + shift, y: base),
                                  width: b.width * CGFloat(1.15 + soft * 0.6),
                                  height: b.width * CGFloat(0.16 + soft * 0.14), alpha: a * 0.7)
            let halo = silhouette(a * 0.22)
                .transformed(by: CGAffineTransform(translationX: shift * 0.6, y: -b.height * 0.012))
                .applyingGaussianBlur(sigma: Double(max(b.width, b.height)) * (0.02 + soft * 0.05))
            return [halo, ambient, contact(a)]
        case .floor:
            let length = CGFloat(style.shadowLength)
            let shear = CGFloat(tan(angle))
            let project = CGAffineTransform(a: 1, b: 0, c: shear * length, d: length,
                                            tx: -shear * length * base, ty: base * (1 - length))
            let cast = silhouette(a * 0.8).transformed(by: project)
            // Sharp near the feet, progressively softer further away.
            let ramp = CIFilter.linearGradient()
            ramp.point0 = CGPoint(x: b.midX, y: base)
            ramp.point1 = CGPoint(x: b.midX, y: base + max(b.height * length, 1))
            ramp.color0 = CIColor(red: 0.04, green: 0.04, blue: 0.04)
            ramp.color1 = CIColor(red: 1, green: 1, blue: 1)
            let blur = CIFilter.maskedVariableBlur()
            blur.inputImage = cast
            blur.mask = (ramp.outputImage ?? CIImage.empty()).cropped(to: cast.extent.insetBy(dx: -100, dy: -100))
            blur.radius = Float(Double(b.height) * (0.008 + soft * 0.05))
            return [blur.outputImage ?? cast, contact(a * 0.8)]
        case .float:
            let gap = b.height * CGFloat(0.03 + style.shadowLength * 0.2)
            let shift = CGFloat(sin(angle)) * b.width * 0.15
            return [ellipse(center: CGPoint(x: b.midX + shift, y: base - gap),
                            width: b.width * CGFloat(0.8 + soft * 0.5),
                            height: b.width * CGFloat(0.08 + soft * 0.12), alpha: a)]
        case .drop:
            let distance = max(b.width, b.height) * CGFloat(0.01 + style.shadowLength * 0.12)
            let moved = silhouette(a).transformed(by: CGAffineTransform(translationX: CGFloat(sin(angle)) * distance,
                                                                        y: -CGFloat(cos(angle)) * distance))
            return [moved.applyingGaussianBlur(sigma: Double(max(b.width, b.height)) * (0.004 + soft * 0.04))]
        }
    }
}
