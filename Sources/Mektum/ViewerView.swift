import AVKit
import MektumCore
import PDFKit
import SwiftUI

/// Shows the selected item by decrypting it in memory. Never writes plaintext to disk.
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
        .frame(minWidth: 420, minHeight: 300)
    }
}

// MARK: - Video / audio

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
                let msg = "This media format can't be played by macOS (supported: MP4, MOV, M4V, MP3, M4A, WAV…). The file is still safely stored.\n\(pi.error?.localizedDescription ?? "")"
                Task { @MainActor in self?.error = msg }
            }
            rateObservation = player.observe(\.rate) { p, _ in
                let playing = p.rate != 0
                Task { @MainActor in PlaybackActivity.shared.isPlaying = playing }
            }
            player.allowsExternalPlayback = false // no AirPlay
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
        // Keep titles out of Now Playing / Control Center.
        v.updatesNowPlayingInfoCenter = false
        return v
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

// MARK: - PDF / image / text

struct DocumentViewer: View {
    @EnvironmentObject var state: AppState
    let item: VaultItem
    @ViewState private var content: Content?
    @ViewState private var error: String?
    @ViewState private var showRaw = false

    enum Content {
        case pdf(PDFDocument)
        case image(NSImage)
        /// `formatted` is set for valid JSON.
        case text(raw: String, formatted: String?, truncated: Bool)
        case empty
        case binary
    }

    private static let maxText = 20 << 20 // show at most 20 MB of text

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
                case .text(let raw, let formatted, let truncated):
                    VStack(spacing: 0) {
                        TextInfoBar(item: item, formatted: formatted, truncated: truncated, showRaw: $showRaw)
                        Divider()
                        TextPreview(text: (showRaw ? nil : formatted) ?? raw)
                    }
                case .empty:
                    Placeholder(symbol: "doc", text: "This file is empty (0 bytes).")
                case .binary:
                    VStack(spacing: 12) {
                        Placeholder(symbol: "doc.questionmark",
                                    text: "This file doesn't look like text, so it can't be previewed.")
                        Button("Export Unencrypted…") { state.export(item) }
                    }
                }
            } else if let error {
                Text(error).foregroundStyle(.secondary)
            } else {
                ProgressView("Decrypting…")
            }
        }
        .task(id: item.id) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in content = nil }
    }

    private func load() async {
        guard item.size <= Self.maxInMemory else {
            error = "This file is too large to open in memory. Use Export Unencrypted if you really need it."
            return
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
                guard let doc = PDFDocument(data: data) else { throw VaultError.corrupted("could not open PDF") }
                content = .pdf(doc)
            case .image:
                guard let img = NSImage(data: data) else { throw VaultError.corrupted("could not open image") }
                content = .image(img)
            default:
                let isJSON = item.isJSON
                let maxText = Self.maxText
                let truncated = data.count > maxText
                content = await Task.detached(priority: .userInitiated) { () -> Content in
                    switch TextDecoding.decode(data.prefix(maxText)) {
                    case .empty: return .empty
                    case .binary: return .binary
                    case .text(let s):
                        var formatted: String?
                        if isJSON, !truncated {
                            formatted = TextDecoding.prettyJSON(s) ?? TextDecoding.prettyJSONLines(s)
                        }
                        return .text(raw: s, formatted: formatted, truncated: truncated)
                    }
                }.value
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct Placeholder: View {
    let symbol: String
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40))
            Text(text).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Small header above text previews: file type, size, JSON formatted/raw switch.
struct TextInfoBar: View {
    let item: VaultItem
    let formatted: String?
    let truncated: Bool
    @Binding var showRaw: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(item.fileExtension.uppercased()).font(.caption.weight(.semibold))
            Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                .font(.caption).foregroundStyle(.secondary)
            if truncated {
                Text("Showing the first 20 MB").font(.caption).foregroundStyle(.orange)
            } else if item.isJSON && formatted == nil {
                Label("Not valid JSON — showing raw text", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            Spacer()
            if formatted != nil {
                Picker("", selection: $showRaw) {
                    Text("Formatted").tag(false)
                    Text("Raw").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// Read-only AppKit text view: fast for large files, selectable, ⌘F find bar.
struct TextPreview: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textColor = .textColor
        tv.backgroundColor = .textBackgroundColor
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.string = text
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
        tv.scroll(.zero)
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
            Text("No built-in preview for this file type.").foregroundStyle(.secondary)
            Text("The file is stored encrypted. To open it in another app you'd have to export it unencrypted — that app may then remember it in its history.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            Button("Export Unencrypted…") { state.export(item) }
        }
        .padding()
    }
}
