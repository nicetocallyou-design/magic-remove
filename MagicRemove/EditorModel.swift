import SwiftUI
import UIKit
import CoreImage
import Photos

enum EditorTool: String, CaseIterable, Identifiable {
    case subject = "Objek", brush = "Kuas", edge = "Tepi", background = "Latar", shadow = "Bayangan", canvas = "Ukuran"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .subject: return "person.and.background.dotted"
        case .brush: return "paintbrush.pointed"
        case .edge: return "circle.dashed"
        case .background: return "photo"
        case .shadow: return "sun.max"
        case .canvas: return "crop"
        }
    }
}

@MainActor
final class EditorModel: ObservableObject {
    private struct Snapshot {
        let full: CGImage
        let small: CGImage
        let chosen: IndexSet
    }

    @Published var preview: UIImage?
    @Published var original: UIImage?
    @Published var showOriginal = false
    @Published var tool: EditorTool = .shadow
    @Published var busy = true
    @Published var notice: String?
    @Published var style = EditStyle() { didSet { render() } }
    @Published var brushKeeps = false
    @Published var brushSize: Double = 30
    @Published var brushHardness: Double = 0.6
    @Published var instanceCount = 0
    @Published var chosen = IndexSet()
    @Published private(set) var undoCount = 0
    @Published private(set) var redoCount = 0

    private var source: CGImage?
    private var fullSource = CIImage.empty()
    private var smallSource = CIImage.empty()
    private var smallScale: CGFloat = 1
    private var fullMask: MaskBitmap?
    private var smallMask: MaskBitmap?
    private var segmentation: SubjectSegmentation?
    private var backgroundPhoto: CIImage?
    private var smallBounds: CGRect = .zero
    private var transform = CGAffineTransform.identity
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var rendering = false
    private var needsRender = false

    var hasSubjects: Bool { segmentation != nil }

    func load(_ image: UIImage) {
        busy = true
        Task {
            let prepared = await Task.detached(priority: .userInitiated) { () -> (CGImage, SubjectSegmentation?, CGImage?)? in
                guard let cg = ImageLoader.normalized(image) else { return nil }
                let segmentation = SubjectSegmentation(image: cg)
                return (cg, segmentation, segmentation?.mask(for: segmentation?.instances ?? IndexSet()))
            }.value
            guard let (cg, segmentation, mask) = prepared else {
                busy = false
                notice = "Foto ini tidak bisa dibuka."
                return
            }
            let small = ImageLoader.resized(cg, maxSide: 1500)
            source = cg
            fullSource = CIImage(cgImage: cg)
            smallSource = CIImage(cgImage: small)
            smallScale = CGFloat(small.width) / CGFloat(cg.width)
            fullMask = MaskBitmap(width: cg.width, height: cg.height, image: mask)
            smallMask = MaskBitmap(width: small.width, height: small.height, image: mask)
            self.segmentation = segmentation
            original = UIImage(cgImage: small)
            instanceCount = segmentation?.instances.count ?? 0
            chosen = segmentation?.instances ?? IndexSet()
            smallBounds = smallMask?.bounds() ?? .zero
            if mask == nil {
                notice = "Objek tidak terdeteksi otomatis. Pakai Kuas untuk menghapus latarnya."
                tool = .brush
            }
            busy = false
            render()
        }
    }

    func setBackgroundPhoto(_ image: UIImage) {
        guard let cg = ImageLoader.normalized(image) else { return }
        backgroundPhoto = CIImage(cgImage: cg)
        style.background = .photo
    }

    // MARK: Rendering

    /// Coalesces requests so that only one preview is computed at a time.
    func render() {
        guard !busy, let maskImage = smallMask?.image() else { return }
        if rendering { needsRender = true; return }
        rendering = true
        let src = smallSource, bounds = smallBounds, style = self.style, photo = backgroundPhoto
        Task {
            let (image, transform) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, CGAffineTransform) in
                let out = Renderer.render(source: src, mask: Renderer.maskImage(maskImage), bounds: bounds,
                                          style: style, backgroundPhoto: photo)
                let cg = Renderer.context.createCGImage(out.image, from: out.image.extent)
                return (cg.map { UIImage(cgImage: $0) }, out.transform)
            }.value
            preview = image
            self.transform = transform
            rendering = false
            if needsRender {
                needsRender = false
                render()
            }
        }
    }

    // MARK: Editing

    private func snapshot() -> Snapshot? {
        guard let full = fullMask?.image(), let small = smallMask?.image() else { return nil }
        return Snapshot(full: full, small: small, chosen: chosen)
    }

    func checkpoint() {
        guard let snap = snapshot() else { return }
        undoStack.append(snap)
        if undoStack.count > 12 { undoStack.removeFirst() }
        redoStack.removeAll()
        undoCount = undoStack.count
        redoCount = 0
    }

    private func restore(_ snap: Snapshot) {
        fullMask?.load(snap.full)
        smallMask?.load(snap.small)
        chosen = snap.chosen
        maskChanged()
    }

    func undo() {
        guard let last = undoStack.popLast(), let now = snapshot() else { return }
        redoStack.append(now)
        undoCount = undoStack.count
        redoCount = redoStack.count
        restore(last)
    }

    func redo() {
        guard let next = redoStack.popLast(), let now = snapshot() else { return }
        undoStack.append(now)
        undoCount = undoStack.count
        redoCount = redoStack.count
        restore(next)
    }

    func maskChanged() {
        smallBounds = smallMask?.bounds() ?? .zero
        render()
    }

    func invertMask() {
        checkpoint()
        fullMask?.invert()
        smallMask?.invert()
        maskChanged()
    }

    func resetMask() {
        apply(subjects: segmentation?.instances ?? IndexSet())
    }

    func toggle(subject index: Int) {
        var next = chosen
        if next.contains(index) { next.remove(index) } else { next.insert(index) }
        if next.isEmpty { notice = "Sisakan minimal satu objek."; return }
        apply(subjects: next)
    }

    private func apply(subjects: IndexSet) {
        guard let segmentation = segmentation else {
            checkpoint()
            fullMask?.load(nil)
            smallMask?.load(nil)
            maskChanged()
            return
        }
        checkpoint()
        chosen = subjects
        busy = true
        Task {
            let mask = await Task.detached(priority: .userInitiated) { segmentation.mask(for: subjects) }.value
            busy = false
            if let mask = mask {
                fullMask?.load(mask)
                smallMask?.load(mask)
            }
            maskChanged()
        }
    }

    /// Converts a preview point (pixels, origin top-left) to source coordinates of the small image.
    private func sourcePoint(_ p: CGPoint) -> CGPoint {
        let height = preview.map { $0.size.height * $0.scale } ?? 0
        return CGPoint(x: p.x, y: height - p.y).applying(transform.inverted())
    }

    func tapped(at previewPoint: CGPoint) {
        guard let segmentation = segmentation else { return }
        let p = sourcePoint(previewPoint)
        let normalized = CGPoint(x: p.x / smallSource.extent.width, y: 1 - p.y / smallSource.extent.height)
        if let index = segmentation.instance(at: normalized) { toggle(subject: index) }
    }

    /// `radius` is measured in preview pixels.
    func stroke(from: CGPoint, to: CGPoint, radius: CGFloat) {
        let scale = max(hypot(transform.a, transform.b), 0.001)
        let a = sourcePoint(from), b = sourcePoint(to)
        let r = radius / scale
        smallMask?.paint(from: a, to: b, radius: r, hardness: CGFloat(brushHardness), keep: brushKeeps)
        let k = 1 / smallScale
        fullMask?.paint(from: CGPoint(x: a.x * k, y: a.y * k), to: CGPoint(x: b.x * k, y: b.y * k),
                        radius: r * k, hardness: CGFloat(brushHardness), keep: brushKeeps)
        render()
    }

    func moveSubject(by fraction: CGSize) {
        style.offset.width += fraction.width
        style.offset.height += fraction.height
    }

    // MARK: Export

    func export(png: Bool, maxSide: CGFloat?) async -> Data? {
        guard let mask = fullMask?.image() else { return nil }
        let src = fullSource, style = self.style, photo = backgroundPhoto
        let k = 1 / smallScale
        let bounds = smallBounds.applying(CGAffineTransform(scaleX: k, y: k))
        return await Task.detached(priority: .userInitiated) {
            let out = Renderer.render(source: src, mask: Renderer.maskImage(mask), bounds: bounds,
                                      style: style, backgroundPhoto: photo)
            return Exporter.data(from: out.image, png: png, maxSide: maxSide)
        }.value
    }
}

enum Exporter {
    static func data(from image: CIImage, png: Bool, maxSide: CGFloat?) -> Data? {
        var output = image
        if let maxSide = maxSide {
            let k = min(1, maxSide / max(image.extent.width, image.extent.height))
            output = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
        }
        if !png {
            output = output.composited(over: CIImage(color: .white).cropped(to: output.extent))
        }
        let rect = output.extent.integral
        guard let cg = Renderer.context.createCGImage(output, from: rect, format: .RGBA8,
                                                      colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        let ui = UIImage(cgImage: cg)
        return png ? ui.pngData() : ui.jpegData(compressionQuality: 0.95)
    }

    static func saveToPhotos(_ data: Data) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            return true
        } catch {
            return false
        }
    }
}
