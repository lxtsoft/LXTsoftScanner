import SwiftUI
import UIKit

struct OCRViewer: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    let documentID: UUID
    let page: ScanPage

    @State private var text = ""
    @State private var isRecognizing = false
    @State private var errorMessage: String?
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isRecognizing {
                    Spacer()
                    VStack(spacing: 16) {
                        ProgressView().controlSize(.large).tint(.scanAccent)
                        Text("正在离线识别简体中文与英文…")
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                    }
                    Spacer()
                } else {
                    TextEditor(text: $text)
                        .font(.body)
                        .padding(10)
                        .scrollContentBackground(.hidden)
                        .background(Color.white)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("OCR 文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = text
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    Menu {
                        Button {
                            saveText()
                        } label: { Label("保存 TXT", systemImage: "doc.plaintext") }
                        if let shareURL {
                            ShareLink(item: shareURL) {
                                Label("分享 TXT", systemImage: "square.and.arrow.up")
                            }
                        }
                        Button {
                            recognize()
                        } label: { Label("重新识别", systemImage: "arrow.clockwise") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button {
                        store.updatePage(documentID: documentID, page: pageWithOCRText)
                        dismiss()
                    } label: {
                        Label("保存到页面", systemImage: "checkmark.circle")
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let existing = page.ocrText, !existing.isEmpty {
                    text = existing
                } else {
                    recognize()
                }
            }
            .errorAlert($errorMessage)
        }
    }

    private var pageWithOCRText: ScanPage {
        var updated = page
        updated.ocrText = text
        return updated
    }

    private func recognize() {
        guard !isRecognizing else { return }
        guard let image = store.loadImage(documentID: documentID, page: page, maxDimension: 4032) else {
            errorMessage = "无法读取这一页图片。"
            return
        }
        isRecognizing = true
        Task {
            do {
                let result = try await OCRService.recognize(image)
                await MainActor.run {
                    text = result.text
                    isRecognizing = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isRecognizing = false
                }
            }
        }
    }

    private func saveText() {
        let url = PDFService.exportsDirectory()
            .appendingPathComponent("OCR-\(String(UUID().uuidString.prefix(8))).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            shareURL = url
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
