import SwiftUI
import UIKit

struct CanvasView: UIViewRepresentable {
    @ObservedObject var model: EditorModel

    func makeUIView(context: Context) -> CanvasUIView {
        let view = CanvasUIView()
        view.model = model
        return view
    }

    func updateUIView(_ view: CanvasUIView, context: Context) {
        view.show(model.showOriginal ? model.original : model.preview)
    }
}

/// Preview with pinch zoom, brush painting, subject dragging and tap-to-select.
@MainActor
final class CanvasUIView: UIView, UIGestureRecognizerDelegate {
    weak var model: EditorModel?

    private let imageView = UIImageView()
    private let cursor = CAShapeLayer()
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var last: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        imageView.backgroundColor = UIColor(patternImage: Self.checker())
        addSubview(imageView)
        cursor.fillColor = UIColor.white.withAlphaComponent(0.15).cgColor
        cursor.strokeColor = UIColor.white.cgColor
        cursor.lineWidth = 1.5
        cursor.isHidden = true
        layer.addSublayer(cursor)

        let draw = UIPanGestureRecognizer(target: self, action: #selector(oneFinger(_:)))
        draw.maximumNumberOfTouches = 1
        let move = UIPanGestureRecognizer(target: self, action: #selector(twoFingers(_:)))
        move.minimumNumberOfTouches = 2
        move.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(resetView))
        double.numberOfTapsRequired = 2
        double.numberOfTouchesRequired = 2
        [draw, move, pinch, tap, double].forEach(addGestureRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func checker() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor(white: 0.82, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            UIColor(white: 0.68, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
            context.fill(CGRect(x: 10, y: 10, width: 10, height: 10))
        }
    }

    func show(_ image: UIImage?) {
        let changedSize = image?.size != imageView.image?.size
        imageView.image = image
        if changedSize { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = imageView.image?.size, size.width > 0, size.height > 0 else { return }
        let room = bounds.insetBy(dx: 20, dy: 20)
        let k = min(room.width / size.width, room.height / size.height)
        imageView.transform = .identity
        imageView.bounds = CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k)
        imageView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        applyZoom()
    }

    private func applyZoom() {
        imageView.transform = CGAffineTransform(translationX: pan.x, y: pan.y).scaledBy(x: zoom, y: zoom)
    }

    /// Image pixels per point of the unzoomed image view.
    private var density: CGFloat {
        guard let image = imageView.image, imageView.bounds.width > 0 else { return 1 }
        return image.size.width * image.scale / imageView.bounds.width
    }

    private func pixel(_ point: CGPoint) -> CGPoint {
        let local = convert(point, to: imageView)
        return CGPoint(x: local.x * density, y: local.y * density)
    }

    private func showCursor(at point: CGPoint) {
        guard let model = model else { return }
        let r = CGFloat(model.brushSize)
        cursor.path = UIBezierPath(ovalIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)).cgPath
        cursor.isHidden = false
    }

    private func paint(from a: CGPoint, to b: CGPoint) {
        guard let model = model else { return }
        let radius = CGFloat(model.brushSize) / zoom * density
        model.stroke(from: pixel(a), to: pixel(b), radius: radius)
    }

    @objc private func oneFinger(_ gesture: UIPanGestureRecognizer) {
        guard let model = model, !model.busy, !model.showOriginal else { return }
        let point = gesture.location(in: self)
        if model.tool == .brush {
            switch gesture.state {
            case .began:
                model.checkpoint()
                let t = gesture.translation(in: self)
                let start = CGPoint(x: point.x - t.x, y: point.y - t.y)
                paint(from: start, to: point)
                last = point
                showCursor(at: point)
            case .changed:
                paint(from: last ?? point, to: point)
                last = point
                showCursor(at: point)
            default:
                last = nil
                cursor.isHidden = true
                model.maskChanged()
            }
        } else if gesture.state == .changed {
            let t = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            let width = imageView.bounds.width * zoom, height = imageView.bounds.height * zoom
            guard width > 0, height > 0 else { return }
            model.moveSubject(by: CGSize(width: t.x / width, height: t.y / height))
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard let model = model, !model.busy, !model.showOriginal else { return }
        let point = gesture.location(in: self)
        if model.tool == .brush {
            model.checkpoint()
            paint(from: point, to: point)
            model.maskChanged()
        } else if model.tool == .subject {
            model.tapped(at: pixel(point))
        }
    }

    @objc private func twoFingers(_ gesture: UIPanGestureRecognizer) {
        let t = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        pan.x += t.x
        pan.y += t.y
        applyZoom()
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        zoom = min(max(zoom * gesture.scale, 0.5), 8)
        gesture.scale = 1
        applyZoom()
    }

    @objc private func resetView() {
        zoom = 1
        pan = .zero
        applyZoom()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
