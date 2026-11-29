import AVKit
import GizliKasaCore
import PDFKit
import SwiftUI

/// Seçili öğeyi bellekte çözerek gösterir. Hiçbir zaman diske düz veri yazmaz.
struct ViewerView: View {
    @EnvironmentObject var state: AppState
    let item: VaultItem

    var body: some View {
        Group {
            switch item.kind {
            case .video, .audio:
                MediaViewer(item: item)
            case .pdf, .image, .text:
                DocumentViewer(item: item)
            case .other:
                Unsupported(item: item)
            }
        }
        .navigationTitle("GizliKasa") // Pencere başlığında dosya adı görünmesin.
        .frame(minWidth: 420, minHeight: 300)
    }
}

// MARK: - Video / Ses

@MainActor
final class MediaController: ObservableObject {
    let player = AVPlayer()
    private var loader: EncryptedAssetLoader?
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    @Published var error: String?

    func load(item: VaultItem, vault: Vault) {
        do {
            let reader = try vault.reader(for: item)
            let loader = EncryptedAssetLoader(reader: reader, item: item)
            self.loader = loader
            let playerItem = AVPlayerItem(asset: loader.asset)
            statusObservation = playerItem.observe(\.status) { [weak self] pi, _ in
                guard pi.status == .failed else { return }
                let msg = "Bu ortam biçimi oynatılamıyor (macOS yalnızca MP4/MOV/M4V/MP3/M4A/WAV gibi biçimleri destekler).\n\(pi.error?.localizedDescription ?? "")"
                Task { @MainActor in self?.error = msg }
            }
            rateObservation = player.observe(\.rate) { p, _ in
                let playing = p.rate != 0
                Task { @MainActor in PlaybackActivity.shared.isPlaying = playing }
            }
            player.allowsExternalPlayback = false // AirPlay ile dışarı aktarma yok
            player.replaceCurrentItem(with: playerItem)
            player.play()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObservation = nil
        rateObservation = nil
        loader?.close()
        loader = nil
        PlaybackActivity.shared.isPlaying = false
    }
}

struct MediaViewer: View {
    @EnvironmentObject var state: AppState
    let item: VaultItem
    @StateObject private var controller = MediaController()

    var body: some View {
        ZStack {
            PlayerView(player: controller.player)
            if let error = controller.error {
                Text(error).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding()
            }
        }
        .onAppear { controller.load(item: item, vault: state.vault) }
        .onDisappear { controller.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in controller.stop() }
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .floating
        v.showsFullScreenToggleButton = true
        v.allowsPictureInPicturePlayback = false
        // "Şimdi Çalıyor" / Denetim Merkezi'nde başlık ve geçmiş görünmesin.
        v.updatesNowPlayingInfoCenter = false
        return v
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

// MARK: - PDF / Resim / Metin

struct DocumentViewer: View {
    @EnvironmentObject var state: AppState
    let item: VaultItem
    @ViewState private var content: Content?
    @ViewState private var error: String?

    enum Content {
        case pdf(PDFDocument)
        case image(NSImage)
        case text(String)
    }

    private static let maxInMemory: UInt64 = 1 << 30 // 1 GiB

    var body: some View {
        Group {
            if let content {
                switch content {
                case .pdf(let doc): PDFKitView(document: doc)
                case .image(let img):
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: img).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                case .text(let s):
                    ScrollView { Text(s).font(.body.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding() }
                }
            } else if let error {
                Text(error).foregroundStyle(.secondary)
            } else {
                ProgressView("Şifre çözülüyor…")
            }
        }
        .task(id: item.id) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in content = nil }
    }

    private func load() async {
        guard item.size <= Self.maxInMemory else {
            error = "Dosya bellekte açmak için çok büyük."; return
        }
        let vault = state.vault
        let item = self.item
        do {
            let data = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                let r = try vault.reader(for: item)
                defer { r.close() }
                return try r.readAll()
            }.value
            switch item.kind {
            case .pdf:
                guard let doc = PDFDocument(data: data) else { throw VaultError.corrupted("PDF açılamadı") }
                content = .pdf(doc)
            case .image:
                guard let img = NSImage(data: data) else { throw VaultError.corrupted("Resim açılamadı") }
                content = .image(img)
            default:
                content = .text(String(decoding: data.prefix(5 << 20), as: UTF8.self))
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.document = document
        return v
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document !== document { nsView.document = document }
    }
}

struct Unsupported: View {
    @EnvironmentObject var state: AppState
    let item: VaultItem

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.questionmark").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("Bu dosya türü için yerleşik önizleme yok.").foregroundStyle(.secondary)
            Text("Dosya kasada şifreli olarak güvende. Başka bir uygulamada açmak için şifresiz dışa aktarmanız gerekir; bu durumda o uygulamanın geçmişinde görünebilir.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            Button("Şifresiz Dışa Aktar…") { state.export(item) }
        }
        .padding()
    }
}
