import SwiftUI
import PhotosUI

struct EditorView: View {
    @StateObject private var model = EditorModel()
    let image: UIImage
    let onClose: () -> Void

    @State private var loaded = false
    @State private var exporting = false
    @State private var confirmClose = false
    @State private var backgroundItem: PhotosPickerItem?

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height && geo.size.width > 700
            VStack(spacing: 0) {
                topBar
                if wide {
                    HStack(spacing: 0) {
                        canvas
                        panel.frame(width: 360)
                    }
                } else {
                    canvas
                    panel.frame(height: min(340, geo.size.height * 0.44))
                }
            }
        }
        .background(Theme.ink.ignoresSafeArea())
        .onAppear {
            guard !loaded else { return }
            loaded = true
            model.load(image)
        }
        .sheet(isPresented: $exporting) { ExportView(model: model) }
        .onChange(of: backgroundItem) { _, item in
            guard let item = item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let photo = UIImage(data: data) {
                    model.setBackgroundPhoto(photo)
                }
                backgroundItem = nil
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            iconButton("xmark", "Tutup") { confirmClose = true }
                .confirmationDialog("Tutup tanpa menyimpan?", isPresented: $confirmClose, titleVisibility: .visible) {
                    Button("Tutup foto ini", role: .destructive, action: onClose)
                }
            iconButton("arrow.uturn.backward", "Urungkan") { model.undo() }.disabled(model.undoCount == 0 || model.busy)
            iconButton("arrow.uturn.forward", "Ulangi") { model.redo() }.disabled(model.redoCount == 0 || model.busy)
            Spacer()
            Image(systemName: "rectangle.lefthalf.inset.filled")
                .frame(width: 44, height: 44)
                .foregroundStyle(model.showOriginal ? Theme.accent : .white)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 60, perform: {}, onPressingChanged: { model.showOriginal = $0 })
                .accessibilityLabel("Tahan untuk melihat foto asli")
                .accessibilityAddTraits(.isButton)
            Button { exporting = true } label: { Label("Simpan", systemImage: "square.and.arrow.down") }
                .buttonStyle(PrimaryButton())
                .disabled(model.busy)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.panel)
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3).frame(width: 44, height: 44)
        }
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }

    private var canvas: some View {
        ZStack(alignment: .top) {
            CanvasView(model: model)
            if let notice = model.notice {
                Button { model.notice = nil } label: {
                    Text(notice).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                }
                .buttonStyle(Chip(selected: true))
                .padding(12)
            }
            if model.busy {
                ProgressView("Menghapus latar…")
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(EditorTool.allCases) { tool in
                    Button { model.tool = tool } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tool.symbol).font(.system(size: 19))
                            Text(tool.rawValue).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(model.tool == tool ? Theme.accent : Color.secondary)
                    }
                    .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch model.tool {
                    case .subject: subjectPanel
                    case .brush: brushPanel
                    case .edge: edgePanel
                    case .background: backgroundPanel
                    case .shadow: shadowPanel
                    case .canvas: sizePanel
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.panel)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var subjectPanel: some View {
        if model.instanceCount > 0 {
            hint("Ketuk objek di foto, atau pilih di sini, untuk menyimpan atau membuangnya.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 8) {
                ForEach(1...model.instanceCount, id: \.self) { index in
                    Button("Objek \(index)") { model.toggle(subject: index) }
                        .buttonStyle(Chip(selected: model.chosen.contains(index)))
                }
            }
        } else {
            hint("Tidak ada objek yang terdeteksi. Gunakan Kuas.")
        }
        HStack {
            Button("Deteksi ulang") { model.resetMask() }.buttonStyle(Chip())
            Button("Balik pilihan") { model.invertMask() }.buttonStyle(Chip())
        }
    }

    @ViewBuilder private var brushPanel: some View {
        HStack {
            Button { model.brushKeeps = false } label: { Label("Hapus", systemImage: "eraser") }
                .buttonStyle(Chip(selected: !model.brushKeeps))
            Button { model.brushKeeps = true } label: { Label("Pulihkan", systemImage: "arrow.counterclockwise") }
                .buttonStyle(Chip(selected: model.brushKeeps))
        }
        LabeledSlider(title: "Ukuran kuas", value: $model.brushSize, range: 4...100)
        LabeledSlider(title: "Ketajaman tepi kuas", value: $model.brushHardness, range: 0...0.98)
        hint("Satu jari melukis. Dua jari untuk zoom dan geser. Ketuk dua kali dengan dua jari untuk mengembalikan tampilan.")
    }

    @ViewBuilder private var edgePanel: some View {
        LabeledSlider(title: "Haluskan tepi", value: $model.style.smooth, range: 0...1)
        LabeledSlider(title: "Kikis atau lebarkan", value: $model.style.expand, range: -1...1)
        LabeledSlider(title: "Lembutkan (feather)", value: $model.style.feather, range: 0...1)
        LabeledSlider(title: "Garis tepi stiker", value: $model.style.outline, range: 0...1)
        if model.style.outline > 0 {
            ColorPicker("Warna garis", selection: $model.style.outlineColor, supportsOpacity: false)
        }
    }

    @ViewBuilder private var backgroundPanel: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 8) {
            ForEach(BackgroundKind.allCases.filter { $0 != .photo }) { kind in
                Button(kind.title) { model.style.background = kind }
                    .buttonStyle(Chip(selected: model.style.background == kind))
            }
            PhotosPicker(selection: $backgroundItem, matching: .images) { Text("Foto lain") }
                .buttonStyle(Chip(selected: model.style.background == .photo))
        }
        if [.color, .gradient, .studio].contains(model.style.background) {
            swatches
            ColorPicker("Warna latar", selection: $model.style.color1, supportsOpacity: false)
        }
        if model.style.background == .gradient {
            ColorPicker("Warna kedua", selection: $model.style.color2, supportsOpacity: false)
        }
        if model.style.background == .blur {
            LabeledSlider(title: "Kekuatan buram", value: $model.style.blur, range: 0.05...1)
        }
    }

    private var swatches: some View {
        let colors: [Color] = [.white, .black, Color(white: 0.86), Color(red: 0.96, green: 0.91, blue: 0.83),
                               Color(red: 0.96, green: 0.76, blue: 0.78), Color(red: 0.72, green: 0.85, blue: 0.96),
                               Color(red: 0.75, green: 0.89, blue: 0.77), Color(red: 0.86, green: 0.15, blue: 0.18),
                               Color(red: 0.10, green: 0.30, blue: 0.75)]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 8) {
            ForEach(colors.indices, id: \.self) { i in
                Button { model.style.color1 = colors[i] } label: {
                    Circle().fill(colors[i]).frame(width: 36, height: 36)
                        .overlay(Circle().stroke(Color.white.opacity(0.35)))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Warna \(i + 1)")
            }
        }
    }

    @ViewBuilder private var shadowPanel: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: 8) {
            ForEach(ShadowKind.allCases) { kind in
                Button {
                    var style = model.style
                    style.shadow = kind
                    // A shadow cannot be seen on a transparent canvas preview very well, so offer a studio backdrop.
                    if kind != .none && style.background == .transparent {
                        style.background = .studio
                        style.color1 = Color(white: 0.88)
                    }
                    model.style = style
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: kind.symbol).font(.title3)
                        Text(kind.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(Chip(selected: model.style.shadow == kind))
            }
        }
        if model.style.shadow != .none {
            LabeledSlider(title: "Kepekatan", value: $model.style.shadowOpacity, range: 0.05...1)
            LabeledSlider(title: "Kelembutan", value: $model.style.shadowSoftness, range: 0...1)
            LabeledSlider(title: "Arah cahaya", value: $model.style.lightAngle, range: -70...70)
            if model.style.shadow != .soft {
                LabeledSlider(title: model.style.shadow == .floor ? "Panjang bayangan" : "Jarak",
                              value: $model.style.shadowLength, range: 0.05...1)
            }
            hint("Bayangan bisa tetap dipakai di latar transparan: pilih Latar, lalu Transparan, dan simpan sebagai PNG.")
        }
    }

    @ViewBuilder private var sizePanel: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 8) {
            ForEach(CanvasRatio.allCases) { ratio in
                Button(ratio.rawValue) { model.style.ratio = ratio }
                    .buttonStyle(Chip(selected: model.style.ratio == ratio))
            }
        }
        LabeledSlider(title: "Ukuran objek", value: $model.style.scale, range: 0.2...2.5)
        HStack {
            Button { model.style.flip.toggle() } label: { Label("Cermin", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                .buttonStyle(Chip(selected: model.style.flip))
            Button("Ke tengah") {
                var style = model.style
                style.offset = .zero
                style.scale = 1
                model.style = style
            }
            .buttonStyle(Chip())
        }
        hint("Seret di foto untuk memindahkan objek.")
    }
}

struct ExportView: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var png = true
    @State private var full = true
    @State private var working = false
    @State private var message: String?
    @State private var shareURL: URL?
    @State private var sharing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Format") {
                    Picker("Format", selection: $png) {
                        Text("PNG (bisa transparan)").tag(true)
                        Text("JPG").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Picker("Resolusi", selection: $full) {
                        Text("HD penuh").tag(true)
                        Text("Hemat (2048 px)").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Button { run { data in
                        message = await Exporter.saveToPhotos(data)
                            ? "Tersimpan di Foto."
                            : "Gagal menyimpan. Izinkan akses Foto di Pengaturan."
                    } } label: { Label("Simpan ke Foto", systemImage: "photo.badge.arrow.down") }
                    Button { run { data in
                        let url = FileManager.default.temporaryDirectory.appendingPathComponent("magic-remove.\(png ? "png" : "jpg")")
                        do {
                            try data.write(to: url, options: .atomic)
                            shareURL = url
                            sharing = true
                        } catch {
                            message = "Gagal menyiapkan file."
                        }
                    } } label: { Label("Bagikan atau simpan ke File", systemImage: "square.and.arrow.up") }
                    Button { run { data in
                        UIPasteboard.general.setData(data, forPasteboardType: png ? "public.png" : "public.jpeg")
                        message = "Disalin. Tempel di aplikasi lain."
                    } } label: { Label("Salin gambar", systemImage: "doc.on.doc") }
                }
                .disabled(working)
                if working { ProgressView("Memproses…") }
                if let message = message { Text(message) }
            }
            .navigationTitle("Simpan hasil")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Selesai") { dismiss() } } }
            .sheet(isPresented: $sharing) {
                if let url = shareURL { ShareSheet(items: [url]) }
            }
        }
    }

    private func run(_ action: @escaping @MainActor (Data) async -> Void) {
        working = true
        message = nil
        Task { @MainActor in
            if let data = await model.export(png: png, maxSide: full ? nil : 2048) {
                await action(data)
            } else {
                message = "Gagal membuat gambar."
            }
            working = false
        }
    }
}
