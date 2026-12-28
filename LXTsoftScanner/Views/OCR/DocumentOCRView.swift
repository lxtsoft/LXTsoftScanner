import SwiftUI
import UIKit

struct DocumentOCRView: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    let documentID: UUID

    @State private var text = ""
    @State private var progress = 0
    @State private var total = 0
    @State private var isRunning = false
    @State private var errorMessage: String?
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isRunning {
                    VStack(spacing: 14) {
                        ProgressView(value: total == 0 ? 0 : Double(progress), total: Double(max(total, 1)))
                            .tint(.scanAccent)
                            .padding(.horizontal, 34)
                        Text("正在识别 \(progress)/\(total) 页")
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                    }
                    .padding(.vertical, 18)
                }

                TextEditor(text: $text)
                    .padding(10)
                    .scrollContentBackground(.hidden)
                    .background(Color.white)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("全文识别")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = text
                    } label: { Image(systemName: "doc.on.doc") }
                    Menu {
                        Button { saveTXT() } label: { Label("保存 TXT", systemImage: "doc.plaintext") }
                        if let shareURL {
                            ShareLink(item: shareURL) { Label("分享 TXT", systemImage: "square.and.arrow.up") }
                        }
                        Button { runOCR() } label: { Label("重新识别", systemImage: "arrow.clockwise") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .onAppear { runOCR() }
            .errorAlert($errorMessage)
        }
    }

    private func runOCR() {
        guard !isRunning, let document = store.document(id: documentID) else { return }
        isRunning = true
        progress = 0
        total = document.pages.count
        text = ""
        Task {
            var output: [String] = []
            for (index, page) in document.pages.enumerated() {
                if let cached = page.ocrText, !cached.isEmpty {
                    output.append("===== 第 \(index + 1) 页 =====\n\(cached)")
                } else if let image = store.loadImage(documentID: documentID, page: page, maxDimension: 4032),
                          let result = try? await OCRService.recognize(image) {
                    output.append("===== 第 \(index + 1) 页 =====\n\(result.text)")
                    var updated = page
                    updated.ocrText = result.text
                    await MainActor.run {
                        store.updatePage(documentID: documentID, page: updated)
                    }
                }
                await MainActor.run { progress = index + 1 }
            }
            let finalText = output.joined(separator: "\n\n")
            await MainActor.run {
                text = finalText
                isRunning = false
                if finalText.isEmpty { errorMessage = "没有识别到可编辑文字。" }
            }
        }
    }

    private func saveTXT() {
        let url = PDFService.exportsDirectory()
            .appendingPathComponent("全文OCR-\(String(UUID().uuidString.prefix(8))).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            shareURL = url
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
