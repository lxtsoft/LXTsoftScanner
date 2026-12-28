import SwiftUI
import UIKit
import PhotosUI
import VisionKit

struct BarcodeReaderView: View {
    @State private var item: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var results: [BarcodeResult] = []
    @State private var showLiveScanner = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 14) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 48))
                            .foregroundStyle(.purple)
                        Text("本地扫码识别")
                            .font(.title3.bold())
                        Text("支持二维码、EAN、Code 128、PDF417、Data Matrix 等常见格式。")
                            .font(.subheadline)
                            .foregroundStyle(Color.scanMuted)
                            .multilineTextAlignment(.center)
                        Button {
                            showLiveScanner = true
                        } label: {
                            Label("实时扫码", systemImage: "camera.viewfinder")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        PhotosPicker(selection: $item, matching: .images) {
                            Label("从图片识别", systemImage: "photo")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.bordered)
                        .tint(.purple)
                    }
                    .padding(20)
                    .background(Color.white.opacity(0.86))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }

                    ForEach(results) { result in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(result.symbology)
                                .font(.caption.bold())
                                .foregroundStyle(.purple)
                            Text(result.value)
                                .font(.body)
                                .textSelection(.enabled)
                            Button {
                                UIPasteboard.general.string = result.value
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                            .font(.caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(Color.white.opacity(0.88))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                }
                .padding(18)
            }
        }
        .navigationTitle("扫码识别")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: item) { _ in load() }
        .fullScreenCover(isPresented: $showLiveScanner) {
            if #available(iOS 16.0, *) {
                ZStack(alignment: .topTrailing) {
                    LiveBarcodeScannerView { values in
                        results = values
                        showLiveScanner = false
                    } onCancel: {
                        showLiveScanner = false
                    }
                    .ignoresSafeArea()

                    Button {
                        showLiveScanner = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                            .background(.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    .padding(.top, 16)
                    .padding(.trailing, 16)
                }
            }
        }
        .errorAlert($errorMessage)
    }

    private func load() {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let loaded = UIImage(data: data) {
                await MainActor.run {
                    image = loaded
                    do {
                        results = try BarcodeService.recognize(in: loaded)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }
}

@available(iOS 16.0, *)
struct LiveBarcodeScannerView: UIViewControllerRepresentable {
    let onResult: ([BarcodeResult]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onResult: onResult, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode()],
            qualityLevel: .accurate,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: true,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            try? uiViewController.startScanning()
        }
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onResult: ([BarcodeResult]) -> Void
        let onCancel: () -> Void

        init(onResult: @escaping ([BarcodeResult]) -> Void, onCancel: @escaping () -> Void) {
            self.onResult = onResult
            self.onCancel = onCancel
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            let values = allItems.compactMap { item -> BarcodeResult? in
                guard case let .barcode(barcode) = item,
                      let value = barcode.payloadStringValue else { return nil }
                return BarcodeResult(value: value, symbology: "二维码 / 条形码")
            }
            if !values.isEmpty { onResult(values) }
        }
    }
}
