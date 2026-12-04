import QuickLook
import SwiftUI

struct FolderInventoryCard: View {
    let store: MonitorStore
    @State private var search = ""
    @State private var filter = FolderInventory.Filter.all
    @State private var selectedID: String?
    @State private var previewURL: URL?

    private var actionsBlocked: Bool {
        store.isScanning || store.isChoosingScanFolder || store.pollingState == .stopped
    }

    var body: some View {
        let currentRows = store.folderInventory?.rows(search: search, filter: filter) ?? []
        let selected = currentRows.first { $0.id == selectedID }
        let rowIDs = currentRows.map(\.id)

        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Explore observed files")
                        .font(Theme.rowNameFont)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if store.folderNavigation.count > 1 {
                        Button("Back") { _ = store.backToParentFolder() }
                            .controlSize(.small)
                            .disabled(actionsBlocked)
                            .help("Returns within the selected root and starts a new read-only scan.")
                    }
                }
                Text(
                    "Up to 100 largest measured files and 256 discovered immediate folders. Search filters only these retained rows—not the entire disk."
                )
                .font(Theme.smallCaption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Search retained names or paths", text: $search)
                        .textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                        .accessibleControlFocus(cornerRadius: 6)
                    }
                }
                .font(Theme.captionFont)
                .padding(8)
                .background(Theme.insetFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Picker("Inventory type", selection: $filter) {
                    ForEach(FolderInventory.Filter.allCases, id: \.self) { type in Text(type.rawValue).tag(type) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                if let inventory = store.folderInventory {
                    Text(disclosure(inventory))
                        .font(Theme.smallCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if currentRows.isEmpty {
                    Text(
                        store.isScanning
                            ? "Collecting observed inventory…"
                            : "No retained rows match. Empty or unmeasured scope is shown by scan status above."
                    )
                    .font(Theme.captionFont)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                } else {
                    List(currentRows, selection: $selectedID) { entry in
                        inventoryRow(entry)
                            .tag(entry.id)
                            .contextMenu {
                                Button("Quick Look") { preview(entry) }.disabled(actionsBlocked)
                                Button("Show in Finder") { reveal(entry) }.disabled(actionsBlocked)
                                if entry.isDirectory {
                                    Button("Scan this folder") { open(entry) }.disabled(actionsBlocked)
                                }
                            }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .frame(height: CGFloat(min(currentRows.count, 6)) * 48 + 12)
                    .onKeyPress(keys: [.space], phases: .down) { press in
                        guard
                            PanelKeyboardPolicy.allowsNamedKey(
                                modifiers: press.modifiers, isEditingText: PanelKeyboardPolicy.textResponderIsActive
                            ), let selected, !actionsBlocked
                        else { return .ignored }
                        preview(selected)
                        return .handled
                    }
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        guard
                            PanelKeyboardPolicy.allowsNamedKey(
                                modifiers: press.modifiers, isEditingText: PanelKeyboardPolicy.textResponderIsActive
                            ), let selected, selected.isDirectory, !actionsBlocked
                        else { return .ignored }
                        open(selected)
                        return .handled
                    }
                }
                if let selected {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(relativePath(selected.url))
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(
                            "Logical: \(ByteFormatter.formatStorage(selected.logicalBytes)) · Allocated: \(selected.allocatedBytes.map(ByteFormatter.formatStorage) ?? "unavailable")"
                        )
                        .font(Theme.smallCaption)
                        .foregroundStyle(Theme.textSecondary)
                        Text(
                            "Allocated bytes are filesystem-reported, not exclusive or recoverable space. Clones, compression, sparse files and hard links affect accounting. Folder sizes are sums of successfully observed files, not atomic snapshots."
                        )
                        .font(Theme.smallCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Quick Look") { preview(selected) }
                            Button("Finder") { reveal(selected) }
                            if selected.isDirectory { Button("Scan Folder") { open(selected) } }
                        }
                        .controlSize(.small)
                        .disabled(actionsBlocked)
                    }
                }
                Text("Read-only. Quick Look is handled by macOS; unsupported file types may only show metadata.")
                    .font(Theme.smallCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .quickLookPreview($previewURL)
        .onChange(of: rowIDs) {
            if !rowIDs.contains(where: { $0 == selectedID }) {
                selectedID = nil
                previewURL = nil
            }
        }
        .onChange(of: store.isChoosingScanFolder) { if store.isChoosingScanFolder { previewURL = nil } }
    }

    private func inventoryRow(_ entry: FolderInventoryEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isDirectory ? "folder" : "doc")
                .foregroundStyle(Theme.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(Theme.captionFont).lineLimit(1)
                Text(
                    entry.isDirectory
                        ? (entry.fileCount == 1 ? "1 observed file" : "\(entry.fileCount) observed files")
                        : relativePath(entry.url)
                )
                .font(Theme.smallCaption).foregroundStyle(Theme.textSecondary)
                .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text(ByteFormatter.formatStorage(entry.logicalBytes)).font(Theme.smallCaption).monospacedDigit()
        }
        .padding(.vertical, 3)
        .help(entry.url.path)
    }

    private func disclosure(_ inventory: FolderInventory) -> String {
        let fileLabel =
            inventory.observedFileCount == 1 ? "1 file measured" : "\(inventory.observedFileCount) files measured"
        var message = "\(fileLabel) · \(inventory.largestFiles.count) largest retained"
        if inventory.omittedDirectoryCount > 0 {
            let folderLabel =
                inventory.omittedDirectoryCount == 1
                ? "1 folder row omitted" : "\(inventory.omittedDirectoryCount) folder rows omitted"
            message += " · \(folderLabel)"
        }
        if store.isScanning || store.scanResultsArePartial { message += " · partial observations" }
        return message
    }

    private func relativePath(_ url: URL) -> String {
        guard let root = store.scanScope.folderURL, url.path.hasPrefix(root.path + "/") else {
            return url.lastPathComponent
        }
        return String(url.path.dropFirst(root.path.count + 1))
    }

    private func preview(_ entry: FolderInventoryEntry) {
        guard let url = store.inventoryActionURL(for: entry) else {
            store.showToast("Item changed or is unavailable · scan again", isError: true)
            return
        }
        previewURL = url
    }

    private func reveal(_ entry: FolderInventoryEntry) {
        guard let url = store.inventoryActionURL(for: entry) else {
            store.showToast("Item changed or is unavailable · scan again", isError: true)
            return
        }
        store.revealInFinder(path: url.path)
    }

    private func open(_ entry: FolderInventoryEntry) {
        guard store.drillIntoFolder(entry) else {
            store.showToast("Folder changed, is unavailable, or the navigation limit was reached", isError: true)
            return
        }
    }
}
