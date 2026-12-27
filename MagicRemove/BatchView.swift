import SwiftUI
import PhotosUI

/// Removes the background of many photos at once and saves each result to Photos.
struct BatchView: View {
    private enum Look: String, CaseIterable, Identifiable {
        case transparent = "Transparan", white = "Putih", studio = "Studio + bayangan"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var items: [PhotosPickerItem] = []
    @State private var look: Look = .transparent
    @State private var results: [UIImage] = []
    @State private var done = 0
    @State private var failed = 0
    @State private var running = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PhotosPicker(selection: $items, maxSelectionCount: 50, matching: .images) {
                        Label(items.isEmpty ? "Pilih foto (maks. 50)" : "\(items.count) foto dipilih", systemImage: "photo.stack")
                    }
                    .buttonStyle(Chip())
                    .disabled(running)
                    Picker("Hasil", selection: $look) {
                        ForEach(Look.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(running)
                    Button(running ? "Hentikan" : "Proses dan simpan ke Foto") {
                        if running { task?.cancel() } else { start() }
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(items.isEmpty)
                    if running || done + failed > 0 {
                        ProgressView(value: Double(done + failed), total: Double(max(items.count, 1)))
                        Text("\(done) tersimpan, \(failed) gagal").font(.footnote).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 10) {
                        ForEach(results.indices, id: \.self) { i in
                            Image(uiImage: results[i]).resizable().scaledToFit()
                                .frame(height: 140)
                                .frame(maxWidth: .infinity)
                                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Banyak foto")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Selesai") { task?.cancel(); dismiss() } } }
        }
    }

    private func start() {
        running = true
        done = 0
        failed = 0
        results = []
        let selected = items, look = self.look
        task = Task { @MainActor in
            for item in selected {
                if Task.isCancelled { break }
                var style = EditStyle()
                switch look {
                case .transparent: break
                case .white: style.background = .color
                case .studio:
                    style.background = .studio
                    style.color1 = Color(white: 0.88)
                    style.shadow = .soft
                }
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data),
                   let output = await Self.process(image, style: style, png: look == .transparent),
                   await Exporter.saveToPhotos(output) {
                    done += 1
                    if let thumb = UIImage(data: output)?.preparingThumbnail(of: CGSize(width: 300, height: 300)) {
                        results.append(thumb)
                    }
                } else {
                    failed += 1
                }
            }
            running = false
        }
    }

    private static func process(_ image: UIImage, style: EditStyle, png: Bool) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let cg = ImageLoader.normalized(image),
                  let segmentation = SubjectSegmentation(image: cg),
                  let mask = segmentation.mask(for: segmentation.instances),
                  let bitmap = MaskBitmap(width: cg.width, height: cg.height, image: mask) else { return nil }
            let output = Renderer.render(source: CIImage(cgImage: cg), mask: Renderer.maskImage(mask),
                                         bounds: bitmap.bounds(), style: style, backgroundPhoto: nil)
            return Exporter.data(from: output.image, png: png, maxSide: nil)
        }.value
    }
}
