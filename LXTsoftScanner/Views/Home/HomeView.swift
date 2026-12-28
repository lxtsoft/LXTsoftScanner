import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

private struct HomeCameraRequest: Identifiable {
    let id = UUID()
    let mode: ScanMode
}

struct HomeView: View {
    @EnvironmentObject private var store: DocumentStore
    @EnvironmentObject private var lockService: AppLockService
    @State private var searchText = ""
    @State private var sort: DocumentSort = .updated
    @State private var showFavoritesOnly = false
    @State private var isGrid = true
    @State private var cameraRequest: HomeCameraRequest?
    @State private var importedItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var selectedMode: ScanMode = .document
    @State private var selectedFolder = "全部文档"
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var folderToDelete: String?
    @State private var folderToRename: String?
    @State private var renameFolderName = ""
    @State private var showRenameFolder = false
    @State private var showMergePicker = false
    @State private var isImporting = false
    @State private var busyText = ""
    @State private var errorMessage: String?

    private let columns = [
        GridItem(.adaptive(minimum: 154), spacing: 14)
    ]

    var filteredDocuments: [ScanDocument] {
        var result = store.documents
        if selectedFolder != "全部文档" {
            result = result.filter { $0.folder == selectedFolder }
        }
        if showFavoritesOnly {
            result = result.filter(\.isFavorite)
        }
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let query = searchText.lowercased()
            result = result.filter { document in
                document.title.lowercased().contains(query)
                || document.tags.contains { $0.lowercased().contains(query) }
                || document.pages.contains { ($0.ocrText ?? "").lowercased().contains(query) }
            }
        }
        switch sort {
        case .updated: result.sort { $0.updatedAt > $1.updatedAt }
        case .created: result.sort { $0.createdAt > $1.createdAt }
        case .name: result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return result
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScanBackground()

            ScrollView {
                LazyVStack(spacing: 22) {
                    hero
                    modeSelector
                    folderBar
                    documentSection

                    if filteredDocuments.isEmpty {
                        EmptyStateView(
                            icon: searchText.isEmpty ? "doc.viewfinder" : "magnifyingglass",
                            title: searchText.isEmpty ? "还没有扫描文档" : "没有匹配结果",
                            message: searchText.isEmpty
                                ? "扫描纸质文件、导入照片或 PDF，所有内容只保存在这台 iPhone 上。"
                                : "试试文档名、标签或 OCR 文字中的其他关键词。"
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 104)
            }
            .scrollDismissesKeyboard(.interactively)

            scanButton
        }
        .navigationTitle("LXTsoft全能扫描")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索文档、标签或 OCR 文字")
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    showFavoritesOnly.toggle()
                } label: {
                    Image(systemName: showFavoritesOnly ? "star.fill" : "star")
                }
                .foregroundStyle(showFavoritesOnly ? .orange : Color.scanAccentDark)
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Picker("排序", selection: $sort) {
                        ForEach(DocumentSort.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    Button {
                        isGrid.toggle()
                    } label: {
                        Label(isGrid ? "列表显示" : "网格显示", systemImage: isGrid ? "list.bullet" : "square.grid.2x2")
                    }
                    Divider()
                    Button {
                        showMergePicker = true
                    } label: {
                        Label("多选合并文档", systemImage: "rectangle.stack.badge.plus")
                    }
                    .disabled(store.documents.count < 2)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }

                Button {
                    showFileImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
            }
        }
        .sheet(isPresented: $showMergePicker) {
            DocumentMergePickerView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showPhotoPicker) {
            PhotosPicker(
                selection: $importedItems,
                maxSelectionCount: 30,
                matching: .images,
                photoLibrary: .shared()
            ) {
                Text("选择照片")
            }
            .onChange(of: importedItems) { _ in
                importedItemsChanged()
            }
        }
        .fullScreenCover(item: $cameraRequest) { request in
            DocumentCameraView { images in
                createDocument(images: images, mode: request.mode, source: .documentCamera)
            } onCancel: {
                cameraRequest = nil
            }
            .ignoresSafeArea()
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf, .image],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .overlay {
            if isImporting {
                BusyOverlay(title: busyText)
            }
        }
        .alert("重命名文件夹", isPresented: $showRenameFolder) {
            TextField("文件夹名称", text: $renameFolderName)
            Button("取消", role: .cancel) {
                folderToRename = nil
                renameFolderName = ""
            }
            Button("保存") {
                if let folder = folderToRename {
                    let newName = renameFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if newName.isEmpty {
                        errorMessage = "文件夹名称不能为空。"
                    } else {
                        store.renameFolder(folder, to: newName)
                        if selectedFolder == folder { selectedFolder = newName }
                    }
                }
                folderToRename = nil
                renameFolderName = ""
            }
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名称", text: $newFolderName)
            Button("取消", role: .cancel) { newFolderName = "" }
            Button("创建") {
                if !store.createFolder(newFolderName) {
                    errorMessage = "文件夹名称为空或已经存在。"
                } else {
                    selectedFolder = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                newFolderName = ""
            }
        }
        .confirmationDialog(
            "管理文件夹“\(folderToDelete ?? "")”",
            isPresented: Binding(
                get: { folderToDelete != nil },
                set: { if !$0 { folderToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let folder = folderToDelete {
                Button("删除文件夹，文档移到“我的文档”", role: .destructive) {
                    store.deleteFolder(folder)
                    if selectedFolder == folder { selectedFolder = "全部文档" }
                    folderToDelete = nil
                }
            }
            Button("取消", role: .cancel) { folderToDelete = nil }
        }
        .errorAlert($errorMessage)
    }

    private var hero: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 9) {
                Text("LXTsoft")
                    .font(.caption.bold())
                    .tracking(1.6)
                    .foregroundStyle(Color.scanAccent)
                Text("把纸质内容\n变成清晰的本地文档")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.scanInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text("智能高清 · 中文英文 OCR · PDF 工具")
                    .font(.caption)
                    .foregroundStyle(Color.scanMuted)
            }
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.scanAccent.opacity(0.10))
                    .frame(width: 112, height: 132)
                    .rotationEffect(.degrees(5))
                Image(systemName: "doc.text.viewfinder")
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(Color.scanAccentDark)
            }
        }
        .padding(20)
        .background(
            LinearGradient(
                colors: [Color.white.opacity(0.96), Color.scanAccent.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 18, x: 0, y: 9)
    }

    private var modeSelector: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "扫描模式", subtitle: "同一个拍摄引擎，使用不同输出优化")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ScanMode.allCases) { mode in
                        Button {
                            selectedMode = mode
                        } label: {
                            VStack(spacing: 7) {
                                Image(systemName: mode.symbol)
                                    .font(.system(size: 20, weight: .medium))
                                Text(mode.title)
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(selectedMode == mode ? Color.white : Color.scanInk)
                            .frame(width: 76, height: 70)
                            .background(selectedMode == mode ? Color.scanAccent : Color.white.opacity(0.80))
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }


    private var folderBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("文件夹")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.scanInk)
                Spacer()
                Button {
                    showNewFolder = true
                } label: {
                    Label("新建", systemImage: "folder.badge.plus")
                        .font(.caption.weight(.medium))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    folderChip("全部文档", icon: "square.grid.2x2")
                    ForEach(store.folders, id: \.self) { folder in
                        folderChip(folder, icon: "folder")
                            .contextMenu {
                                if folder != "我的文档" {
                                    Button {
                                        folderToRename = folder
                                        renameFolderName = folder
                                        showRenameFolder = true
                                    } label: {
                                        Label("重命名文件夹", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        folderToDelete = folder
                                    } label: {
                                        Label("删除文件夹", systemImage: "trash")
                                    }
                                }
                            }
                    }
                }
            }
        }
    }

    private func folderChip(_ folder: String, icon: String) -> some View {
        Button {
            selectedFolder = folder
        } label: {
            Label(folder, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(selectedFolder == folder ? Color.white : Color.scanInk)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(selectedFolder == folder ? Color.scanAccentDark : Color.white.opacity(0.82))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var documentSection: some View {
        VStack(spacing: 14) {
            SectionHeader(
                title: showFavoritesOnly ? "收藏" : (selectedFolder == "全部文档" ? "我的文档" : selectedFolder),
                subtitle: "\(filteredDocuments.count) 份 · 仅本地存储"
            )

            if isGrid {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(filteredDocuments) { document in
                        NavigationLink {
                            DocumentDetailView(documentID: document.id)
                        } label: {
                            DocumentGridCard(document: document)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            contextMenu(for: document)
                        }
                    }
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredDocuments) { document in
                        NavigationLink {
                            DocumentDetailView(documentID: document.id)
                        } label: {
                            DocumentListRow(document: document)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            contextMenu(for: document)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for document: ScanDocument) -> some View {
        Button {
            store.toggleFavorite(documentID: document.id)
        } label: {
            Label(document.isFavorite ? "取消收藏" : "收藏", systemImage: document.isFavorite ? "star.slash" : "star")
        }
        Button {
            toggleLock(for: document)
        } label: {
            Label(document.isLocked ? "解除文档锁" : "添加文档锁", systemImage: document.isLocked ? "lock.open" : "lock")
        }
        Menu {
            ForEach(store.folders, id: \.self) { folder in
                Button {
                    store.move(documentID: document.id, to: folder)
                } label: {
                    Label(folder, systemImage: document.folder == folder ? "checkmark.circle.fill" : "folder")
                }
            }
        } label: {
            Label("移动到文件夹", systemImage: "folder")
        }
        Button(role: .destructive) {
            store.deleteDocument(documentID: document.id)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }


    private func toggleLock(for document: ScanDocument) {
        if !document.isLocked && !lockService.isEnabled {
            errorMessage = "请先在“设置”中启用 App 锁并设置密码，再为文档单独加锁。"
            return
        }
        store.toggleLock(documentID: document.id)
        if document.isLocked {
            lockService.lockDocument(document.id)
        }
    }

    private var scanButton: some View {
        Button {
            cameraRequest = HomeCameraRequest(mode: selectedMode)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "viewfinder")
                Text("扫描")
                    .fontWeight(.semibold)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .frame(height: 56)
            .background(Color.scanAccentDark)
            .clipShape(Capsule())
            .shadow(color: Color.scanAccentDark.opacity(0.25), radius: 14, x: 0, y: 8)
        }
        .padding(.trailing, 20)
        .padding(.bottom, 14)
        .contextMenu {
            Button {
                showPhotoPicker = true
            } label: {
                Label("从照片导入", systemImage: "photo.on.rectangle")
            }
            Button {
                showFileImporter = true
            } label: {
                Label("从文件导入", systemImage: "folder")
            }
        }
    }

    private func importedItemsChanged() {
        guard !importedItems.isEmpty else { return }
        isImporting = true
        busyText = "正在导入并优化页面…"
        let items = importedItems
        importedItems = []
        Task {
            var images: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    images.append(image)
                }
            }
            await MainActor.run {
                showPhotoPicker = false
                if images.isEmpty {
                    errorMessage = "没有读取到可用照片。"
                } else {
                    createDocument(images: images, mode: selectedMode, source: .photoImport)
                }
                isImporting = false
            }
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            isImporting = true
            busyText = "正在读取文件…"
            Task {
                var images: [UIImage] = []
                do {
                    for url in urls {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        if url.pathExtension.lowercased() == "pdf" {
                            images.append(contentsOf: try PDFService.pdfPageImages(from: url))
                        } else if let image = UIImage(contentsOfFile: url.path) {
                            images.append(image)
                        }
                    }
                    await MainActor.run {
                        if images.isEmpty {
                            errorMessage = "文件中没有可用页面。"
                        } else {
                            createDocument(images: images, mode: selectedMode, source: .photoImport)
                        }
                        isImporting = false
                    }
                } catch {
                    await MainActor.run {
                        errorMessage = error.localizedDescription
                        isImporting = false
                    }
                }
            }
        }
    }

    private func createDocument(
        images: [UIImage],
        mode: ScanMode,
        source: ScanPageProcessingSource
    ) {
        do {
            _ = try store.createDocument(
                title: "扫描 \(Date().chineseShortString)",
                mode: mode,
                images: images,
                source: source
            )
            cameraRequest = nil
        } catch {
            errorMessage = error.localizedDescription
            cameraRequest = nil
        }
    }
}

struct DocumentGridCard: View {
    @EnvironmentObject private var store: DocumentStore
    let document: ScanDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
                if let first = document.pages.first {
                    PageThumbnailView(documentID: document.id, page: first, maxDimension: 560)
                        .padding(8)
                } else {
                    Image(systemName: "doc")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Color.scanMuted)
                }

                if document.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(Color.scanInk.opacity(0.82))
                        .clipShape(Circle())
                        .padding(9)
                }
            }
            .aspectRatio(0.76, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.07), radius: 12, x: 0, y: 7)

            HStack(spacing: 6) {
                if document.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Text(document.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.scanInk)
                    .lineLimit(2)
            }

            HStack {
                Text("\(document.pageCount) 页")
                Spacer()
                Text(document.updatedAt.chineseShortString)
            }
            .font(.caption2)
            .foregroundStyle(Color.scanMuted)
        }
    }
}

struct DocumentListRow: View {
    let document: ScanDocument

    var body: some View {
        HStack(spacing: 14) {
            if let first = document.pages.first {
                PageThumbnailView(documentID: document.id, page: first, maxDimension: 280)
                    .frame(width: 76, height: 94)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 10).fill(Color.white).frame(width: 76, height: 94)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(document.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.scanInk)
                    .lineLimit(1)
                Text("\(document.pageCount) 页 · \(document.updatedAt.chineseShortString)")
                    .font(.caption)
                    .foregroundStyle(Color.scanMuted)
                if !document.tags.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(document.tags.prefix(2), id: \.self) { TagChip(text: $0) }
                    }
                }
            }
            Spacer()
            if document.isFavorite {
                Image(systemName: "star.fill").foregroundStyle(.orange)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color.white.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct DocumentMergePickerView: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<UUID> = []
    @State private var mergedTitle = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("合并后名称（留空自动生成）", text: $mergedTitle)
                }

                Section {
                    if store.documents.isEmpty {
                        Text("还没有可合并的文档。")
                            .foregroundStyle(Color.scanMuted)
                    } else {
                        ForEach(store.documents) { document in
                            Button {
                                toggle(document.id)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selectedIDs.contains(document.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedIDs.contains(document.id) ? Color.scanAccentDark : Color.scanMuted)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(document.title)
                                            .foregroundStyle(Color.scanInk)
                                            .lineLimit(1)
                                        Text("\(document.pageCount) 页 · \(document.updatedAt.chineseShortString)")
                                            .font(.caption)
                                            .foregroundStyle(Color.scanMuted)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("选择顺序按列表从上到下")
                } footer: {
                    Text("至少选择两份文档。原文档不会被修改。")
                }
            }
            .navigationTitle("合并文档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("合并") { mergeSelectedDocuments() }
                        .disabled(selectedIDs.count < 2)
                }
            }
        }
        .errorAlert($errorMessage)
    }

    private func toggle(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func mergeSelectedDocuments() {
        let orderedIDs = store.documents.map(\.id).filter { selectedIDs.contains($0) }
        do {
            _ = try store.mergeDocuments(orderedIDs, title: mergedTitle)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

