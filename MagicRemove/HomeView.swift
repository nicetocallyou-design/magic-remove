import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PickedPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
}

@main
struct MagicRemoveApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct HomeView: View {
    @State private var photo: PickedPhoto?
    @State private var item: PhotosPickerItem?
    @State private var camera = false
    @State private var files = false
    @State private var batch = false
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            if let photo = photo {
                EditorView(image: photo.image) { self.photo = nil }
                    .id(photo.id)
            } else {
                start
            }
        }
        .onChange(of: item) { _, item in
            guard let item = item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { open(data) }
                self.item = nil
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { photo = PickedPhoto(image: $0) }.ignoresSafeArea()
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { open(data) } else { error = "File tidak bisa dibaca." }
        }
        .sheet(isPresented: $batch) { BatchView() }
    }

    private func open(_ data: Data) {
        if let image = UIImage(data: data) {
            error = nil
            photo = PickedPhoto(image: image)
        } else {
            error = "Format gambar ini tidak didukung."
        }
    }

    private var start: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 60)
                VStack(spacing: 8) {
                    Text("Magic Remove").font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("Hapus latar foto, beri bayangan studio, simpan dalam HD.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: 12) {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label("Pilih foto", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButton())
                    HStack(spacing: 10) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            tile("Kamera", "camera") { camera = true }
                        }
                        tile("File", "folder") { files = true }
                        tile("Tempel", "doc.on.clipboard") {
                            if let image = UIPasteboard.general.image {
                                photo = PickedPhoto(image: image)
                            } else {
                                error = "Tidak ada gambar di papan klip."
                            }
                        }
                    }
                    Button { batch = true } label: {
                        Label("Proses banyak foto sekaligus", systemImage: "photo.stack").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Chip())
                }
                .frame(maxWidth: 440)
                if let error = error { Text(error).foregroundStyle(.orange) }
                Text("Semua diproses di perangkat ini. Foto tidak dikirim ke mana pun.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private func tile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title2)
                Text(title).font(.footnote)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(Chip())
    }
}
