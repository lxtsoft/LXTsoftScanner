import SwiftUI
import UIKit
import PhotosUI

private enum IDSide: String, Identifiable {
    case front
    case back
    var id: String { rawValue }
    var title: String { self == .front ? "身份证人像面" : "身份证国徽面" }
}

struct IDCardToolView: View {
    @State private var frontImage: UIImage?
    @State private var backImage: UIImage?
    @State private var frontItem: PhotosPickerItem?
    @State private var backItem: PhotosPickerItem?
    @State private var captureSide: IDSide?
    @State private var resultURL: URL?
    @State private var resultImage: UIImage?
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 8) {
                        Image(systemName: "person.text.rectangle")
                            .font(.system(size: 46))
                            .foregroundStyle(.green)
                        Text("证件双面复印")
                            .font(.title3.bold())
                        Text("按提示添加正反面，自动裁边并合成一页 A4。请仅处理你有权使用的证件。")
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.86))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    sideCard(side: .front, image: frontImage, picker: $frontItem)
                    sideCard(side: .back, image: backImage, picker: $backItem)

                    Button {
                        compose()
                    } label: {
                        Text("生成证件 A4")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(frontImage == nil || backImage == nil)

                    if let resultURL {
                        VStack(spacing: 10) {
                            ShareLink(item: resultURL) {
                                Label("分享证件页", systemImage: "square.and.arrow.up")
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
        .navigationTitle("证件复印")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: frontItem) { _ in load(frontItem, side: .front) }
        .onChange(of: backItem) { _ in load(backItem, side: .back) }
        .fullScreenCover(item: $captureSide) { side in
            DocumentCameraView { images in
                if let image = images.first { assign(image, to: side) }
                captureSide = nil
            } onCancel: {
                captureSide = nil
            }
            .ignoresSafeArea()
        }
        .errorAlert($errorMessage)
    }

    private func sideCard(side: IDSide, image: UIImage?, picker: Binding<PhotosPickerItem?>) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text(side.title).font(.headline)
                Spacer()
                Text(image == nil ? "未添加" : "已添加")
                    .font(.caption)
                    .foregroundStyle(image == nil ? Color.gray : Color.green)
            }
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.scanLine, style: StrokeStyle(lineWidth: 1, dash: [6]))
                    .frame(height: 150)
                    .overlay {
                        Image(systemName: "person.crop.rectangle")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(Color.scanMuted)
                    }
            }
            HStack(spacing: 10) {
                PhotosPicker(selection: picker, matching: .images) {
                    Label("照片", systemImage: "photo")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    captureSide = side
                } label: {
                    Label("拍摄", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .tint(.green)
        }
        .padding(16)
        .background(Color.white.opacity(0.86))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func load(_ item: PhotosPickerItem?, side: IDSide) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                await MainActor.run { assign(image, to: side) }
            }
        }
    }

    private func assign(_ image: UIImage, to side: IDSide) {
        let processed: UIImage
        if let quad = AutoCropService.detectQuad(in: image) {
            processed = AutoCropService.correctedImage(image, quad: quad)
        } else {
            processed = image
        }
        if side == .front { frontImage = processed } else { backImage = processed }
    }


    private func saveToPhotos() {
        guard let resultImage else {
            errorMessage = "没有可保存的证件页。"
            return
        }
        Task {
            do {
                try await PhotoLibraryService.save([resultImage])
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func compose() {
        guard let frontImage, let backImage else { return }
        let output = IDCardService.compose(front: frontImage, back: backImage)
        guard let data = output.jpegData(compressionQuality: 0.92) else {
            errorMessage = "证件页生成失败。"
            return
        }
        let url = PDFService.exportsDirectory()
            .appendingPathComponent("证件复印-\(String(UUID().uuidString.prefix(8))).jpg")
        do {
            try data.write(to: url, options: .atomic)
            resultURL = url
            resultImage = output
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
