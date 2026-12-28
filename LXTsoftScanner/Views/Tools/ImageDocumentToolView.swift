import SwiftUI
import UIKit
import PhotosUI

struct ImageDocumentToolView: View {
    @EnvironmentObject private var store: DocumentStore
    @State private var items: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var resultURL: URL?
    @State private var saveAsDocument = true

    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 14) {
                        Image(systemName: "photo.stack.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(.blue)
                        Text("把多张图片排成 PDF")
                            .font(.title3.bold())
                        Text("自动应用智能高清，按选择顺序写入 A4 页面。")
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                            .multilineTextAlignment(.center)
                        PhotosPicker(
                            selection: $items,
                            maxSelectionCount: 50,
                            matching: .images
                        ) {
                            Label("选择图片", systemImage: "photo.on.rectangle")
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

                    if !images.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                                    VStack(spacing: 5) {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 96, height: 124)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                        Text("\(index + 1)").font(.caption2)
                                    }
                                }
                            }
                        }
                        Toggle("同时保存到我的文档", isOn: $saveAsDocument)
                            .padding(14)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        Button {
                            generate()
                        } label: {
                            Text("生成 PDF")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.scanAccentDark)
                    }

                    if let resultURL {
                        ShareLink(item: resultURL) {
                            Label("分享 PDF", systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding(18)
            }
            if isLoading { BusyOverlay(title: "正在生成 PDF…") }
        }
        .navigationTitle("图片转 PDF")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: items) { _ in loadPhotos() }
        .errorAlert($errorMessage)
    }

    private func loadPhotos() {
        guard !items.isEmpty else { return }
        isLoading = true
        let selected = items
        Task {
            var loaded: [UIImage] = []
            for item in selected {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    loaded.append(image)
                }
            }
            await MainActor.run {
                images = loaded
                isLoading = false
            }
        }
    }

    private func generate() {
        guard !images.isEmpty else { return }
        isLoading = true
        let imagesToProcess = images
        Task {
            do {
                if saveAsDocument {
                    _ = try await MainActor.run {
                        try store.createDocument(
                            title: "图片 PDF \(Date().chineseShortTime)",
                            mode: .document,
                            images: imagesToProcess
                        )
                    }
                }
                let pages = imagesToProcess.map {
                    (page: ScanPage(imageFileName: "temp", filter: .smartHD), image: $0)
                }
                let url = try PDFService.makePDF(
                    title: "图片文档",
                    pages: pages,
                    watermark: WatermarkConfiguration()
                )
                await MainActor.run {
                    resultURL = url
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }
}

private extension Date {
    var chineseShortTime: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M-d HHmm"
        return formatter.string(from: self)
    }
}
