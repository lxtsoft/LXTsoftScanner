import SwiftUI
import UIKit
import PhotosUI

struct LongImageToolView: View {
    @State private var items: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var resultURL: URL?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 14) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 42))
                            .foregroundStyle(.orange)
                        Text("多张截图拼成一张长图")
                            .font(.title3.bold())
                        Text("按选择顺序纵向拼接，宽度统一，最长输出 12000 像素。")
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                            .multilineTextAlignment(.center)
                        PhotosPicker(selection: $items, maxSelectionCount: 50, matching: .images) {
                            Label("选择截图", systemImage: "photo.on.rectangle")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .padding(20)
                    .background(Color.white.opacity(0.86))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    if !images.isEmpty {
                        HStack {
                            Text("已选择 \(images.count) 张")
                                .font(.headline)
                            Spacer()
                            Button("生成") { generate() }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                        }
                        .padding(14)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    if let resultURL {
                        VStack(spacing: 10) {
                            ShareLink(item: resultURL) {
                                Label("分享长图", systemImage: "square.and.arrow.up")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            Button {
                                saveToPhotos(resultURL)
                            } label: {
                                Label("保存到照片", systemImage: "photo")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                }
                .padding(18)
            }
            if isLoading { BusyOverlay(title: "正在拼接长图…") }
        }
        .navigationTitle("拼长图")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: items) { _ in loadPhotos() }
        .errorAlert($errorMessage)
    }

    private func loadPhotos() {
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


    private func saveToPhotos(_ url: URL) {
        guard let image = UIImage(contentsOfFile: url.path) else {
            errorMessage = "无法读取长图。"
            return
        }
        isLoading = true
        Task {
            do {
                try await PhotoLibraryService.save([image])
                await MainActor.run { isLoading = false }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func generate() {
        guard !images.isEmpty else { return }
        isLoading = true
        Task {
            do {
                let pages = images.map {
                    (page: ScanPage(imageFileName: "temp", filter: .original), image: $0)
                }
                let url = try PDFService.makeLongImage(pages: pages)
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
