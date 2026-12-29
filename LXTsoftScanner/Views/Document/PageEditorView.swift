import SwiftUI
import PhotosUI

struct PageEditorView: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    let documentID: UUID
    @State private var page: ScanPage
    @State private var originalImage: UIImage?
    @State private var previewImage: UIImage?
    @State private var showCrop = false
    @State private var showAnnotation = false
    @State private var showOCR = false
    @State private var shareURL: URL?
    @State private var isProcessing = false
    @State private var errorMessage: String?

    init(documentID: UUID, page: ScanPage) {
        self.documentID = documentID
        _page = State(initialValue: page)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.scanInk.ignoresSafeArea()
                VStack(spacing: 0) {
                    preview
                    editorControls
                }
                if isProcessing { BusyOverlay(title: "正在应用智能高清…") }
            }
            .navigationTitle("编辑页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        store.updatePage(documentID: documentID, page: page)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            incrementRotation()
                        } label: { Label("向右旋转", systemImage: "rotate.right") }
                        Button {
                            flipVertically()
                        } label: { Label("上下翻转", systemImage: "arrow.up.arrow.down") }
                        Button {
                            mirrorHorizontally()
                        } label: { Label("左右镜像", systemImage: "arrow.left.and.right") }
                        Button {
                            showCrop = true
                        } label: { Label("手动裁角", systemImage: "crop") }
                        Button {
                            showAnnotation = true
                        } label: { Label("手写批注", systemImage: "pencil.tip") }
                        Button {
                            showOCR = true
                        } label: { Label("识别文字", systemImage: "text.viewfinder") }
                        Button {
                            exportPage()
                        } label: { Label("分享本页 JPG", systemImage: "square.and.arrow.up") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showCrop) {
                if let originalImage {
                    CropEditorView(original: originalImage, initialQuad: page.cropQuad) { quad in
                        page.cropQuad = quad
                        commitAndRefresh()
                    }
                }
            }
            .sheet(isPresented: $showAnnotation) {
                if let originalImage {
                    AnnotationEditorView(
                        original: originalImage,
                        page: pageWithoutAnnotations,
                        initialStrokes: page.annotations
                    ) { strokes in
                        page.annotations = strokes
                        commitAndRefresh()
                    }
                }
            }
            .sheet(isPresented: $showOCR) {
                OCRViewer(documentID: documentID, page: page)
                    .environmentObject(store)
                    .onDisappear {
                        if let refreshed = store.document(id: documentID)?.pages.first(where: { $0.id == page.id }) {
                            page = refreshed
                            refreshPreview()
                        }
                    }
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL { ActivityView(items: [shareURL]) }
            }
            .onAppear {
                originalImage = store.loadOriginal(documentID: documentID, page: page)
                refreshPreview()
            }
            .errorAlert($errorMessage)
        }
    }

    private var preview: some View {
        ZStack {
            Color.black
            if let previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editorControls: some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(ScanFilter.allCases) { filter in
                        Button {
                            page.filter = filter
                            commitAndRefresh()
                        } label: {
                            VStack(spacing: 7) {
                                Image(systemName: filter.symbol)
                                    .font(.system(size: 18, weight: .medium))
                                Text(filter.shortTitle)
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(page.filter == filter ? Color.scanAccentDark : Color.scanMuted)
                            .frame(width: 62, height: 58)
                            .background(page.filter == filter ? Color.scanAccent.opacity(0.16) : Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 2) {
                editorButton(icon: "crop.rotate", title: "裁角") { showCrop = true }
                editorButton(icon: "rotate.right", title: "旋转") { incrementRotation() }
                editorButton(icon: "arrow.left.and.right", title: "镜像") { mirrorHorizontally() }
                editorButton(icon: "pencil.tip", title: "批注") { showAnnotation = true }
                editorButton(icon: "text.viewfinder", title: "OCR") { showOCR = true }
                editorButton(icon: "square.and.arrow.up", title: "导出") { exportPage() }
            }
            .padding(.horizontal, 6)
        }
        .padding(.top, 14)
        .padding(.bottom, 22)
        .background(Color(red: 0.07, green: 0.10, blue: 0.09))
    }

    private func editorButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 19, weight: .medium))
                Text(title).font(.caption2)
            }
            .foregroundStyle(.white.opacity(0.92))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
        }
        .buttonStyle(.plain)
    }

    private var pageWithoutAnnotations: ScanPage {
        var copy = page
        copy.annotations = []
        return copy
    }

    private func incrementRotation() {
        page.rotationQuarterTurns = (page.rotationQuarterTurns + 1) % 4
        commitAndRefresh()
    }

    // Render order is flipVertical then rotate(r). Left-multiplying V or H
    // in display space transforms (r, f) as derived below so manual fixes
    // stay exact at any current rotation.
    private func flipVertically() {
        page.rotationQuarterTurns = (4 - page.rotationQuarterTurns) % 4
        page.flipVertical.toggle()
        commitAndRefresh()
    }

    private func mirrorHorizontally() {
        page.rotationQuarterTurns = (2 - page.rotationQuarterTurns + 4) % 4
        page.flipVertical.toggle()
        commitAndRefresh()
    }

    private func commitAndRefresh() {
        store.updatePage(documentID: documentID, page: page)
        refreshPreview()
    }

    private func refreshPreview() {
        guard let originalImage else { return }
        let currentPage = page
        isProcessing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let rendered = ImageProcessingService.render(
                page: currentPage,
                original: originalImage,
                maxDimension: 2600
            )
            DispatchQueue.main.async {
                previewImage = rendered
                isProcessing = false
            }
        }
    }

    private func exportPage() {
        do {
            shareURL = try store.exportPage(documentID: documentID, pageID: page.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
