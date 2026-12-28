import SwiftUI
import UIKit
import PhotosUI

struct BookSplitToolView: View {
    @State private var item: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var seam: Double = 0.5
    @State private var results: [UIImage] = []
    @State private var resultURLs: [URL] = []
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 14) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 46))
                            .foregroundStyle(.brown)
                        Text("书籍跨页拆分")
                            .font(.title3.bold())
                        Text("拍摄左右两页后，移动中线将一张图拆成两页。")
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                            .multilineTextAlignment(.center)
                        PhotosPicker(selection: $item, matching: .images) {
                            Label("选择跨页照片", systemImage: "photo")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.brown)
                    }
                    .padding(20)
                    .background(Color.white.opacity(0.86))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 330)
                            .overlay(alignment: .leading) {
                                GeometryReader { proxy in
                                    Rectangle()
                                        .fill(Color.orange)
                                        .frame(width: 2, height: proxy.size.height)
                                        .offset(x: proxy.size.width * seam)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14))

                        HStack {
                            Text("左页")
                            Slider(value: $seam, in: 0.35...0.65)
                            Text("右页")
                        }
                        .font(.caption)
                        .padding(14)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                        Button {
                            split(image)
                        } label: {
                            Text("拆分")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.brown)
                    }

                    if results.count == 2 {
                        HStack(spacing: 12) {
                            ForEach(Array(results.enumerated()), id: \.offset) { index, image in
                                VStack {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(maxHeight: 260)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                    Text(index == 0 ? "左页" : "右页")
                                        .font(.caption)
                                }
                            }
                        }
                        VStack(spacing: 10) {
                            ShareLink(items: resultURLs) {
                                Label("分享两张图片", systemImage: "square.and.arrow.up")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            Button {
                                saveToPhotos()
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
        }
        .navigationTitle("书籍拆分")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: item) { _ in load() }
        .errorAlert($errorMessage)
    }

    private func load() {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let loaded = UIImage(data: data) {
                await MainActor.run {
                    if let quad = AutoCropService.detectQuad(in: loaded) {
                        image = AutoCropService.correctedImage(loaded, quad: quad)
                    } else {
                        image = loaded
                    }
                    results = []
                    resultURLs = []
                }
            }
        }
    }


    private func saveToPhotos() {
        guard !results.isEmpty else { return }
        Task {
            do {
                try await PhotoLibraryService.save(results)
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func split(_ image: UIImage) {
        results = AutoCropService.splitBookSpread(image, seamRatio: seam)
        resultURLs = results.enumerated().compactMap { index, image in
            guard let data = image.jpegData(compressionQuality: 0.92) else { return nil }
            let url = PDFService.exportsDirectory()
                .appendingPathComponent("书籍拆页-\(index + 1)-\(String(UUID().uuidString.prefix(6))).jpg")
            do {
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
    }
}
