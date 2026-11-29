import GizliKasaCore
import SwiftUI
import UniformTypeIdentifiers

struct VaultView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var dropTargeted = false
    @ViewState private var pendingDelete: VaultItem?
    @ViewState private var showChangePassword = false
    @ViewState private var search = ""

    private var filtered: [VaultItem] {
        search.isEmpty ? state.items : state.items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationSplitView {
            List(filtered, selection: $state.selection) { item in
                ItemRow(item: item)
                    .tag(item.id)
                    .contextMenu {
                        Button("Şifresiz Dışa Aktar…") { state.export(item) }
                        Divider()
                        Button("Kasadan Sil…", role: .destructive) { pendingDelete = item }
                    }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Ara")
            .overlay {
                if state.items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down").font(.largeTitle)
                        Text("Dosyaları buraya sürükleyin")
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 300)
        } detail: {
            if let item = state.selectedItem {
                ViewerView(item: item).id(item.id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "lock.doc").font(.system(size: 48))
                    Text("Görüntülemek için bir dosya seçin\nveya dosyaları pencereye sürükleyin")
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { state.pickFiles() } label: { Label("Dosya Ekle", systemImage: "plus") }
                    .help("Dosya veya klasör şifreleyip ekle")
                Menu {
                    Picker("Otomatik kilit", selection: $state.autoLockMinutes) {
                        Text("1 dakika").tag(1)
                        Text("5 dakika").tag(5)
                        Text("15 dakika").tag(15)
                        Text("Kapalı").tag(0)
                    }
                    Button("Ana Parolayı Değiştir…") { showChangePassword = true }
                } label: { Label("Ayarlar", systemImage: "gearshape") }
                Button { state.lock() } label: { Label("Kilitle", systemImage: "lock") }
                    .keyboardShortcut("l", modifiers: [.command])
                    .help("Kasayı kilitle (⌘L)")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let s = state.importStatus {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Şifreleniyor (\(s.index)/\(s.total)): \(s.fileName)").font(.caption).lineLimit(1)
                    ProgressView(value: s.fraction)
                }
                .padding(10)
                .background(.bar)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: handleDrop)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.08))
                    .overlay(Text("Bırakın — şifrelenip kasaya eklenecek").font(.title3.bold()))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .confirmationDialog("Bu dosya kasadan kalıcı olarak silinsin mi?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { item in
            Button("Sil", role: .destructive) { state.delete(item) }
        } message: { item in Text(item.name) }
        .alert("Orijinal dosyalar silinsin mi?",
               isPresented: Binding(get: { !state.originalsToOfferDeletion.isEmpty },
                                    set: { if !$0 { state.originalsToOfferDeletion = [] } })) {
            let urls = state.originalsToOfferDeletion
            Button("Orijinalleri Kalıcı Olarak Sil", role: .destructive) { state.deleteOriginals(urls) }
            Button("Sakla", role: .cancel) {}
        } message: {
            Text("\(state.originalsToOfferDeletion.count) dosya şifrelenip kasaya eklendi. Şifresiz orijinaller hâlâ diskte duruyor ve Finder'da görünür. Silinirlerse Çöp Sepeti'ne gitmez.")
        }
        .alert("Hata", isPresented: Binding(get: { state.errorMessage != nil },
                                           set: { if !$0 { state.errorMessage = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: { Text(state.errorMessage ?? "") }
        .sheet(isPresented: $showChangePassword) { ChangePasswordView() }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        let collector = URLCollector()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { collector.append(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) { state.importFiles(collector.urls) }
        return true
    }
}

private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []
    func append(_ u: URL) { lock.withLock { storage.append(u) } }
    var urls: [URL] { lock.withLock { storage } }
}

struct ItemRow: View {
    let item: VaultItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol).frame(width: 22).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text("\(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)) · \(item.addedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

extension VaultItem {
    var symbol: String {
        switch kind {
        case .video: return "film"
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .text: return "doc.text"
        case .other: return "doc"
        }
    }
}
