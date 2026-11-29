import HushboxCore
import SwiftUI
import UniformTypeIdentifiers

/// Main unlocked window: sidebar (library / folders / tags), file list, viewer.
struct LibraryView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } content: {
            ItemListView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 320)
        } detail: {
            if let item = state.selectedItem {
                ViewerView(item: item).id(item.id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "lock.doc").font(.system(size: 48))
                    Text("Select a file to view it\nor drop files anywhere in this window")
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Hushbox") // never show file names in the window title
        .toolbar {
            ToolbarItemGroup {
                Button { state.pickFiles() } label: { Label("Add Files", systemImage: "plus") }
                    .help("Encrypt and add files or folders (⌘O)")
                Button { state.lock() } label: { Label("Lock", systemImage: "lock") }
                    .help("Lock the vault (⌘L)")
                Button { state.panic() } label: { Label("Panic", systemImage: "eye.slash") }
                    .help("Panic: lock and hide instantly (\(PanicHotKey.displayString))")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let s = state.importStatus {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Encrypting (\(s.index)/\(s.total)): \(s.fileName)").font(.caption).lineLimit(1)
                    ProgressView(value: s.fraction)
                }
                .padding(10)
                .background(.bar)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadFileURLs(providers) { state.importFiles($0) }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.08))
                    .overlay(Text("Drop to encrypt into \(state.sidebarTitle)").font(.title3.bold()))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .alert("Delete the original files?",
               isPresented: Binding(get: { !state.originalsToOfferDeletion.isEmpty },
                                    set: { if !$0 { state.originalsToOfferDeletion = [] } })) {
            let urls = state.originalsToOfferDeletion
            Button("Delete Originals Permanently", role: .destructive) { state.deleteOriginals(urls) }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("\(state.originalsToOfferDeletion.count) file(s) were encrypted into Hushbox. The unencrypted originals are still on disk and visible in Finder. Deleted originals do not go to the Trash.")
        }
        .alert("Error", isPresented: Binding(get: { state.errorMessage != nil },
                                            set: { if !$0 { state.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(state.errorMessage ?? "") }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var newFolderName = ""
    @ViewState private var showNewFolder = false
    @ViewState private var renaming: VaultFolder?
    @ViewState private var renameText = ""
    @ViewState private var deleting: VaultFolder?

    var body: some View {
        List(selection: $state.sidebar) {
            Section("Library") {
                row("All Files", "tray.full", .all)
                row("Unfiled", "tray", .unfiled)
                    .itemDropTarget(state: state, folder: nil)
            }
            Section {
                ForEach(state.folders) { folder in
                    row(folder.name, "folder", .folder(folder.id))
                        .itemDropTarget(state: state, folder: folder.id)
                        .contextMenu {
                            Button("Rename…") { renameText = folder.name; renaming = folder }
                            Button("Delete Folder…", role: .destructive) { deleting = folder }
                        }
                }
                if state.folders.isEmpty {
                    Text("No folders yet").font(.caption).foregroundStyle(.tertiary)
                }
            } header: {
                HStack {
                    Text("Folders")
                    Spacer()
                    Button { newFolderName = ""; showNewFolder = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .help("New Folder (⇧⌘N)")
                }
            }
            Section("Tags") {
                ForEach(state.tags, id: \.self) { tag in
                    row(tag, "tag", .tag(tag))
                }
                if state.tags.isEmpty {
                    Text("Right-click a file to tag it").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
        .listStyle(.sidebar)
        .onReceive(NotificationCenter.default.publisher(for: .newFolderRequested)) { _ in
            newFolderName = ""; showNewFolder = true
        }
        .alert("New Folder", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") {
                if let f = state.createFolder(named: newFolderName) { state.sidebar = .folder(f.id) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Folder", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let f = renaming { state.renameFolder(f.id, to: renameText) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete folder “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Folder", role: .destructive) { if let f = deleting { state.deleteFolder(f.id) } }
        } message: {
            Text("Files inside it are not deleted; they move to Unfiled.")
        }
    }

    private func row(_ title: String, _ icon: String, _ tag: SidebarItem) -> some View {
        Label(title, systemImage: icon)
            .badge(state.count(for: tag))
            .tag(tag)
    }
}

private struct ItemDropTarget: ViewModifier {
    let state: AppState
    /// nil = root ("Unfiled").
    let folder: UUID?
    @ViewState private var targeted = false

    func body(content: Content) -> some View {
        content
            .listRowBackground(targeted ? Color.accentColor.opacity(0.25) : Color.clear)
            .onDrop(of: [.plainText, .fileURL], isTargeted: $targeted) { providers in
                // Files from Finder: import straight into this folder.
                if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
                    loadFileURLs(providers) { urls in
                        Task { @MainActor in state.importFiles(urls, into: .some(folder)) }
                    }
                    return true
                }
                // Items dragged from the file list: move.
                loadItemIDs(providers) { ids in
                    Task { @MainActor in state.move(ids, to: folder) }
                }
                return true
            }
    }
}

extension View {
    fileprivate func itemDropTarget(state: AppState, folder: UUID?) -> some View {
        modifier(ItemDropTarget(state: state, folder: folder))
    }
}

// MARK: - File list

struct ItemListView: View {
    @EnvironmentObject var state: AppState
    @ViewState private var pendingDelete: VaultItem?
    @ViewState private var tagging: VaultItem?
    @ViewState private var renaming: VaultItem?
    @ViewState private var renameText = ""

    var body: some View {
        List(state.visibleItems, selection: $state.selection) { item in
            ItemRow(item: item, folderName: showsFolder ? state.folderName(item.folderID) : nil)
                .tag(item.id)
                .onDrag { NSItemProvider(object: item.id.uuidString as NSString) }
                .contextMenu { menu(for: item) }
        }
        .searchable(text: $state.search, placement: .toolbar, prompt: "Search names and tags")
        .navigationTitle(state.sidebarTitle)
        .overlay {
            if state.visibleItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: state.search.isEmpty ? "tray.and.arrow.down" : "magnifyingglass")
                        .font(.largeTitle)
                    Text(state.search.isEmpty ? "Drag files here" : "No results")
                }
                .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Permanently delete this file from the vault?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) { state.delete(item) }
        } message: { item in Text(item.name) }
        .sheet(item: $tagging) { item in TagEditor(item: item) }
        .alert("Rename File", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let i = renaming { state.rename(i, to: renameText) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var showsFolder: Bool {
        switch state.sidebar ?? .all {
        case .all, .tag: return true
        default: return false
        }
    }

    @ViewBuilder
    private func menu(for item: VaultItem) -> some View {
        Menu("Move to Folder") {
            Button("Unfiled") { state.move([item.id], to: nil) }.disabled(item.folderID == nil)
            if !state.folders.isEmpty { Divider() }
            ForEach(state.folders) { f in
                Button(f.name) { state.move([item.id], to: f.id) }.disabled(item.folderID == f.id)
            }
            Divider()
            Button("New Folder…") {
                NotificationCenter.default.post(name: .newFolderRequested, object: nil)
            }
        }
        Button("Edit Tags…") { tagging = item }
        Button("Rename…") { renameText = item.name; renaming = item }
        Divider()
        Button("Export Unencrypted…") { state.export(item) }
        Divider()
        Button("Delete from Vault…", role: .destructive) { pendingDelete = item }
    }
}

struct ItemRow: View {
    let item: VaultItem
    let folderName: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol).frame(width: 22).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                    if let folderName {
                        Text("·")
                        Image(systemName: "folder").imageScale(.small)
                        Text(folderName).lineLimit(1)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if !item.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(item.tags, id: \.self) { TagChip(text: $0) }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct TagChip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Color.accentColor.opacity(0.18), in: Capsule())
            .foregroundStyle(Color.accentColor)
            .lineLimit(1)
    }
}

struct TagEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    @ViewState private var tags: [String] = []
    @ViewState private var newTag = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tags").font(.headline)
            Text(item.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)

            HStack {
                TextField("Add a tag and press Return", text: $newTag)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if !tags.isEmpty {
                FlowRow(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        HStack(spacing: 3) {
                            Text(tag)
                            Button { tags.removeAll { $0 == tag } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain)
                        }
                        .font(.callout)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                    }
                }
            }

            let suggestions = state.tags.filter { !tags.contains($0) }
            if !suggestions.isEmpty {
                Text("Existing tags").font(.caption).foregroundStyle(.secondary)
                FlowRow(spacing: 6) {
                    ForEach(suggestions, id: \.self) { tag in
                        Button("+ \(tag)") { tags.append(tag) }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    add()
                    state.setTags(tags, for: item)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { tags = item.tags }
    }

    private func add() {
        let parts = newTag.split(separator: ",").map(String.init)
        tags = Vault.normalizeTags(tags + parts)
        newTag = ""
    }
}

/// Simple wrapping layout for tag chips.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > width, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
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

extension Notification.Name {
    static let newFolderRequested = Notification.Name("Hushbox.newFolderRequested")
}

// MARK: - Drag & drop helpers

private final class Collector<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T] = []
    func append(_ v: T) { lock.withLock { storage.append(v) } }
    var values: [T] { lock.withLock { storage } }
}

func loadFileURLs(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
    let group = DispatchGroup()
    let collector = Collector<URL>()
    for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url { collector.append(url) }
            group.leave()
        }
    }
    group.notify(queue: .main) { MainActor.assumeIsolated { completion(collector.values) } }
}

func loadItemIDs(_ providers: [NSItemProvider], completion: @escaping @MainActor ([UUID]) -> Void) {
    let group = DispatchGroup()
    let collector = Collector<UUID>()
    for p in providers where p.canLoadObject(ofClass: NSString.self) {
        group.enter()
        _ = p.loadObject(ofClass: NSString.self) { s, _ in
            if let s = s as? String, let id = UUID(uuidString: s) { collector.append(id) }
            group.leave()
        }
    }
    group.notify(queue: .main) { MainActor.assumeIsolated { completion(collector.values) } }
}
