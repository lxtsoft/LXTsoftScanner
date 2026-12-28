import SwiftUI
import UniformTypeIdentifiers

private enum PDFToolMode: String, CaseIterable, Identifiable {
    case merge
    case split
    case compress

    var id: String { rawValue }

    var title: String {
        switch self {
        case .merge: return "合并 PDF"
        case .split: return "拆分 PDF"
        case .compress: return "压缩 PDF"
        }
    }

    var subtitle: String {
        switch self {
        case .merge: return "按选择顺序合并所有页面"
        case .split: return "每页生成一个独立 PDF"
        case .compress: return "降低内嵌图片体积，保留页面尺寸"
        }
    }

    var icon: String {
        switch self {
        case .merge: return "arrow.triangle.merge"
        case .split: return "scissors"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        }
    }
}

struct PDFToolsView: View {
    @State private var mode: PDFToolMode = .merge
    @State private var urls: [URL] = []
    @State private var showFileImporter = false
    @State private var isProcessing = false
    @State private var errorMessage: String?
    @State private var resultURLs: [URL] = []
    @State private var selectedPageIndex = 0
    @State private var selectedPDFPageCount = 0

    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    Picker("模式", selection: $mode) {
                        ForEach(PDFToolMode.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 12) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(Color.scanAccent)
                        Text(mode.title)
                            .font(.title3.bold())
                        Text(mode.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                        Button {
                            showFileImporter = true
                        } label: {
                            Label(filePickerTitle, systemImage: "plus")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.scanAccent)
                    }
                    .padding(20)
                    .background(Color.white.opacity(0.86))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    if !urls.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                                HStack(spacing: 12) {
                                    Image(systemName: "doc.richtext")
                                        .foregroundStyle(.red)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(url.lastPathComponent)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Text("第 \(index + 1) 个文件")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        urls.remove(at: index)
                                        refreshPageCount()
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(13)
                                if index < urls.count - 1 { Divider().padding(.leading, 46) }
                            }
                        }
                        .background(Color.white.opacity(0.86))
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                        if mode == .split && selectedPDFPageCount > 0 {
                            VStack(spacing: 12) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("提取单页")
                                            .font(.subheadline.weight(.semibold))
                                        Text("只导出当前选择的一页，不拆分整份 PDF")
                                            .font(.caption)
                                            .foregroundStyle(Color.scanMuted)
                                    }
                                    Spacer()
                                    Text("\(selectedPageIndex + 1) / \(selectedPDFPageCount)")
                                        .font(.subheadline.monospacedDigit().weight(.semibold))
                                }
                                Stepper(
                                    "选择页码",
                                    value: $selectedPageIndex,
                                    in: 0...max(0, selectedPDFPageCount - 1)
                                )
                                Button {
                                    processSinglePage()
                                } label: {
                                    Label("仅提取第 \(selectedPageIndex + 1) 页", systemImage: "doc.on.doc")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .buttonStyle(.bordered)
                                .tint(.scanAccentDark)
                            }
                            .padding(15)
                            .background(Color.white.opacity(0.86))
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }

                        Button {
                            process()
                        } label: {
                            Text(mode.title)
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.scanAccentDark)
                    }

                    if !resultURLs.isEmpty {
                        ShareLink(items: resultURLs) {
                            Label("分享处理结果", systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .padding(18)
            }
            if isProcessing { BusyOverlay(title: "正在处理 PDF…") }
        }
        .navigationTitle("PDF 工具")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: mode == .merge
        ) { result in
            switch result {
            case .success(let selected):
                do {
                    let copied = try importSecurityScopedFiles(selected)
                    if mode == .merge {
                        urls.append(contentsOf: copied)
                    } else {
                        urls = Array(copied.prefix(1))
                    }
                    refreshPageCount()
                } catch {
                    errorMessage = error.localizedDescription
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .onChange(of: mode) { _ in
            urls = []
            resultURLs = []
            refreshPageCount()
        }
        .errorAlert($errorMessage)
    }


    private var filePickerTitle: String {
        switch mode {
        case .merge: return "添加 PDF 文件"
        case .split: return "选择要拆分的 PDF"
        case .compress: return "选择要压缩的 PDF"
        }
    }

    private func importSecurityScopedFiles(_ selected: [URL]) throws -> [URL] {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("LXTsoftPDF导入", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return try selected.map { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let destination = directory.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: url, to: destination)
            return destination
        }
    }

    private func refreshPageCount() {
        guard let url = urls.first, mode == .split else {
            selectedPDFPageCount = 0
            selectedPageIndex = 0
            return
        }
        selectedPDFPageCount = PDFService.pageCount(of: url)
        selectedPageIndex = min(selectedPageIndex, max(0, selectedPDFPageCount - 1))
    }

    private func process() {
        guard !urls.isEmpty else {
            errorMessage = "请先选择 PDF 文件。"
            return
        }
        isProcessing = true
        resultURLs = []
        Task {
            do {
                let output: [URL]
                switch mode {
                case .merge:
                    output = [try PDFService.mergePDFs(urls)]
                case .split:
                    output = try PDFService.splitPDF(urls[0])
                case .compress:
                    output = [try PDFService.compressPDF(urls[0])]
                }
                await MainActor.run {
                    resultURLs = output
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isProcessing = false
                }
            }
        }
    }

    private func processSinglePage() {
        guard let url = urls.first, selectedPDFPageCount > 0 else {
            errorMessage = "请先选择包含页面的 PDF 文件。"
            return
        }
        isProcessing = true
        resultURLs = []
        let pageIndex = selectedPageIndex
        Task {
            do {
                let output = try PDFService.extractPDFPage(url, pageIndex: pageIndex)
                await MainActor.run {
                    resultURLs = [output]
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isProcessing = false
                }
            }
        }
    }
}
