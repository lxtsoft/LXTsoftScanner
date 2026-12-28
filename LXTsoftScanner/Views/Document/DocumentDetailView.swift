import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

private struct SharePayload: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct DocumentDetailView: View {
    @EnvironmentObject private var store: DocumentStore
    @EnvironmentObject private var lockService: AppLockService
    @Environment(\.dismiss) private var dismiss
    let documentID: UUID

    @State private var editPage: ScanPage?
    @State private var showCamera = false
    @State private var importedItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var sharePayload: SharePayload?
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showTags = false
    @State private var tagsText = ""
    @State private var showWatermark = false
    @State private var showOCRAll = false
    @State private var busyText = ""
    @State private var errorMessage: String?
    @State private var isListMode = false

    private var document: ScanDocument? {
        store.document(id: documentID)
    }

    var body: some View {
        Group {
            if let document {
                if document.isLocked && !lockService.isDocumentUnlocked(document.id) {
                    DocumentLockGateView(document: document)
                } else {
                    content(document)
                }
            } else {
                EmptyStateView(
                    icon: "doc.badge.ellipsis",
                    title: "文档不存在",
                    message: "它可能已经被删除。"
                )
            }
        }
        .navigationTitle(document?.title ?? "文档")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let document, !document.isLocked || lockService.isDocumentUnlocked(document.id) {
                toolbarContent
            }
        }
        .sheet(item: $editPage) { page in
            PageEditorView(documentID: documentID, page: page)
        }
        .sheet(isPresented: $showCamera) {
            DocumentCameraView { images in
                showCamera = false
                addImages(images, source: .documentCamera)
            } onCancel: {
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showPhotoPicker) {
            NavigationStack {
                VStack(spacing: 28) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(Color.scanAccent)
                    Text("选择要加入文档的照片")
                        .font(.headline)
                    PhotosPicker(
                        selection: $importedItems,
                        maxSelectionCount: 30,
                        matching: .images
                    ) {
                        Text("打开照片库")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.scanAccent)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.horizontal, 34)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
                .navigationTitle("导入照片")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showPhotoPicker = false }
                    }
                }
                .onChange(of: importedItems) { _ in
                    importPhotos()
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $sharePayload) { payload in
            ActivityView(items: payload.urls)
        }
        .sheet(isPresented: $showWatermark) {
            if let document {
                WatermarkSettingsView(document: document)
                    .environmentObject(store)
            }
        }
        .sheet(isPresented: $showOCRAll) {
            DocumentOCRView(documentID: documentID)
                .environmentObject(store)
        }
        .alert("重命名", isPresented: $showRename) {
            TextField("文档名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") { store.rename(documentID: documentID, title: renameText) }
        }
        .alert("标签", isPresented: $showTags) {
            TextField("用逗号分隔，例如：发票, 工作", text: $tagsText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                store.setTags(
                    tagsText.split(separator: ",").map(String.init),
                    documentID: documentID
                )
            }
        } message: {
            Text("标签只保存在本机，可用于搜索。")
        }
        .overlay {
            if !busyText.isEmpty { BusyOverlay(title: busyText) }
        }
        .errorAlert($errorMessage)
    }

    @ViewBuilder
    private func content(_ document: ScanDocument) -> some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    documentHeader(document)
                    pageSection(document)
                }
                .padding(18)
            }
        }
    }

    private func documentHeader(_ document: ScanDocument) -> some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(document.title)
                        .font(.title2.bold())
                        .foregroundStyle(Color.scanInk)
                    Text("\(document.pageCount) 页 · \(document.scanMode.title)模式 · \(document.updatedAt.chineseShortString)")
                        .font(.caption)
                        .foregroundStyle(Color.scanMuted)
                }
                Spacer()
                Image(systemName: document.scanMode.symbol)
                    .font(.system(size: 25, weight: .light))
                    .foregroundStyle(Color.scanAccent)
                    .frame(width: 54, height: 54)
                    .background(Color.scanAccent.opacity(0.10))
                    .clipShape(Circle())
            }

            if !document.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(document.tags, id: \.self) { TagChip(text: $0) }
                    }
                }
            }

            HStack(spacing: 10) {
                quickAction(icon: "viewfinder", title: "续扫") { showCamera = true }
                quickAction(icon: "photo.on.rectangle", title: "照片") { showPhotoPicker = true }
                quickAction(icon: "text.viewfinder", title: "全文识别") { showOCRAll = true }
                quickAction(icon: "doc.richtext", title: "PDF") { exportPDF() }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.86))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func quickAction(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 19, weight: .medium))
                Text(title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(Color.scanAccentDark)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.scanAccent.opacity(0.09))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func pageSection(_ document: ScanDocument) -> some View {
        VStack(spacing: 12) {
            SectionHeader(
                title: "页面",
                subtitle: isListMode ? "长按列表项可拖动排序" : "点击页面编辑、裁角、识别或导出"
            )

            if isListMode {
                List {
                    ForEach(document.pages) { page in
                        Button {
                            editPage = page
                        } label: {
                            pageListRow(page, document: document)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                store.deletePage(documentID: documentID, pageID: page.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                    .onMove { source, destination in
                        store.movePages(documentID: documentID, from: source, to: destination)
                    }
                }
                .listStyle(.plain)
                .scrollDisabled(true)
                .frame(height: CGFloat(document.pages.count) * 118 + 12)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], spacing: 18) {
                    ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                        VStack(spacing: 8) {
                            Button {
                                editPage = page
                            } label: {
                                ZStack(alignment: .topLeading) {
                                    PageThumbnailView(documentID: documentID, page: page, maxDimension: 620)
                                        .frame(maxWidth: .infinity)
                                        .aspectRatio(0.72, contentMode: .fit)
                                        .padding(8)
                                        .background(Color.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    Text("\(index + 1)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .frame(width: 24, height: 24)
                                        .background(Color.scanInk.opacity(0.78))
                                        .clipShape(Circle())
                                        .padding(12)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    editPage = page
                                } label: { Label("编辑", systemImage: "slider.horizontal.3") }
                                Button {
                                    try? store.duplicatePage(documentID: documentID, pageID: page.id)
                                } label: { Label("复制页面", systemImage: "plus.square.on.square") }
                                Button(role: .destructive) {
                                    store.deletePage(documentID: documentID, pageID: page.id)
                                } label: { Label("删除", systemImage: "trash") }
                            }

                            HStack {
                                Text(page.filter.shortTitle)
                                Spacer()
                                Text("\(index + 1)/\(document.pageCount)")
                            }
                            .font(.caption2)
                            .foregroundStyle(Color.scanMuted)
                            .padding(.horizontal, 4)
                        }
                    }
                }
            }
        }
    }

    private func pageListRow(_ page: ScanPage, document: ScanDocument) -> some View {
        HStack(spacing: 12) {
            PageThumbnailView(documentID: documentID, page: page, maxDimension: 260)
                .frame(width: 74, height: 96)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text("第 \((document.pages.firstIndex(of: page) ?? 0) + 1) 页")
                    .font(.subheadline.weight(.semibold))
                Text("\(page.filter.title) · \(page.ocrText == nil ? "未识别" : "已识别")")
                    .font(.caption)
                    .foregroundStyle(Color.scanMuted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                Button {
                    withAnimation { isListMode.toggle() }
                } label: {
                    Label(isListMode ? "网格显示" : "列表排序", systemImage: isListMode ? "square.grid.2x2" : "list.bullet")
                }
                Button {
                    renameText = document?.title ?? ""
                    showRename = true
                } label: { Label("重命名", systemImage: "pencil") }
                Button {
                    tagsText = document?.tags.joined(separator: ", ") ?? ""
                    showTags = true
                } label: { Label("管理标签", systemImage: "tag") }
                Button {
                    if let document { store.toggleFavorite(documentID: document.id) }
                } label: {
                    Label(document?.isFavorite == true ? "取消收藏" : "收藏", systemImage: document?.isFavorite == true ? "star.slash" : "star")
                }
                Button {
                    toggleDocumentLock()
                } label: {
                    Label(document?.isLocked == true ? "解除文档锁" : "添加文档锁", systemImage: document?.isLocked == true ? "lock.open" : "lock")
                }
                Button {
                    showWatermark = true
                } label: { Label("水印", systemImage: "textformat.abc.dottedunderline") }

                Divider()

                Button { exportPDF() } label: { Label("分享 PDF", systemImage: "doc.richtext") }
                Button { exportLongImage() } label: { Label("生成长图", systemImage: "rectangle.portrait.and.arrow.right") }
                Button { exportAllJPG() } label: { Label("导出全部 JPG", systemImage: "photo.stack") }
                Button { saveAllJPGToPhotos() } label: { Label("保存 JPG 到照片", systemImage: "photo.badge.arrow.down") }
                Button { printDocument() } label: { Label("打印", systemImage: "printer") }

                Divider()

                Button(role: .destructive) {
                    store.deleteDocument(documentID: documentID)
                    dismiss()
                } label: { Label("删除文档", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }


    private func toggleDocumentLock() {
        guard let document else { return }
        if !document.isLocked && !lockService.isEnabled {
            errorMessage = "请先在“设置”中启用 App 锁并设置密码，再为文档单独加锁。"
            return
        }
        store.toggleLock(documentID: document.id)
        if document.isLocked {
            lockService.lockDocument(document.id)
        }
    }

    private func importPhotos() {
        guard !importedItems.isEmpty else { return }
        busyText = "正在添加页面…"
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
                addImages(images, source: .photoImport)
                busyText = ""
            }
        }
    }

    private func addImages(_ images: [UIImage], source: ScanPageProcessingSource) {
        guard !images.isEmpty else { return }
        do {
            try store.addPages(documentID: documentID, images: images, source: source)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportPDF() {
        busyText = "正在生成 PDF…"
        Task {
            do {
                let url = try store.exportDocumentPDF(documentID: documentID)
                await MainActor.run {
                    busyText = ""
                    sharePayload = SharePayload(urls: [url])
                }
            } catch {
                await MainActor.run {
                    busyText = ""
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func exportLongImage() {
        busyText = "正在生成长图…"
        Task {
            do {
                let url = try store.exportDocumentLongImage(documentID: documentID)
                await MainActor.run {
                    busyText = ""
                    sharePayload = SharePayload(urls: [url])
                }
            } catch {
                await MainActor.run {
                    busyText = ""
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func exportAllJPG() {
        busyText = "正在导出图片…"
        Task {
            do {
                let urls = try store.exportAllPages(documentID: documentID)
                await MainActor.run {
                    busyText = ""
                    sharePayload = SharePayload(urls: urls)
                }
            } catch {
                await MainActor.run {
                    busyText = ""
                    errorMessage = error.localizedDescription
                }
            }
        }
    }


    private func saveAllJPGToPhotos() {
        busyText = "正在保存到照片…"
        Task {
            do {
                let urls = try store.exportAllPages(documentID: documentID)
                let images = urls.compactMap { UIImage(contentsOfFile: $0.path) }
                try await PhotoLibraryService.save(images)
                await MainActor.run {
                    busyText = ""
                }
            } catch {
                await MainActor.run {
                    busyText = ""
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func printDocument() {
        busyText = "正在准备打印…"
        Task {
            do {
                let url = try store.exportDocumentPDF(documentID: documentID)
                await MainActor.run {
                    busyText = ""
                    if let data = try? Data(contentsOf: url) {
                        let controller = UIPrintInteractionController.shared
                        let info = UIPrintInfo.printInfo()
                        info.outputType = .general
                        info.jobName = document?.title ?? "扫描文档"
                        controller.printInfo = info
                        controller.printingItem = data
                        controller.present(animated: true, completionHandler: nil)
                    }
                }
            } catch {
                await MainActor.run {
                    busyText = ""
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

struct WatermarkSettingsView: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    let documentID: UUID
    @State private var configuration: WatermarkConfiguration

    init(document: ScanDocument) {
        documentID = document.id
        _configuration = State(initialValue: document.watermark)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("启用文字水印", isOn: $configuration.enabled)
                    TextField("水印文字", text: $configuration.text)
                    Toggle("平铺", isOn: $configuration.tiled)
                }
                Section("样式") {
                    HStack {
                        Text("透明度")
                        Slider(value: $configuration.opacity, in: 0.03...0.5)
                        Text("\(Int(configuration.opacity * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("角度")
                        Slider(value: $configuration.angle, in: -45...45)
                        Text("\(Int(configuration.angle))°")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("水印")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if var document = store.document(id: documentID) {
                            document.watermark = configuration
                            store.updateDocument(document)
                        }
                        dismiss()
                    }
                }
            }
        }
    }

}
