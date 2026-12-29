import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct RemoveWatermarkView: View {
    private struct BrushStroke: Identifiable {
        let id = UUID()
        let points: [CGPoint]
        let widthFraction: CGFloat
    }

    @State private var selectedItem: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var resultURL: URL?
    @State private var strokes: [BrushStroke] = []
    @State private var currentPoints: [CGPoint] = []
    @State private var currentWidthFraction: CGFloat = 0.06
    @State private var brushSize = 30.0
    @State private var isProcessing = false
    @State private var showFileImporter = false
    @State private var showCamera = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 18) {
                    header

                    if let image {
                        editor(image)
                        brushControls
                        actionButtons
                        if let resultURL {
                            resultActions(resultURL)
                        }
                    } else {
                        importPanel
                    }
                }
                .padding(18)
            }

            if isProcessing {
                BusyOverlay(title: "正在本地填充水印区域…")
            }
        }
        .navigationTitle("去水印")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedItem) { _ in loadPhoto() }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { loadFile(url) }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            DocumentCameraView { images in
                if let first = images.first { assign(first) }
                showCamera = false
            } onCancel: {
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .errorAlert($errorMessage)
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "eraser.fill")
                .font(.system(size: 42))
                .foregroundStyle(.teal)
            Text("涂抹去除图片水印")
                .font(.title3.bold())
            Text("用手指涂满水印本身，再点“开始去除”。算法会从周围取色并填充，全程在本机完成。请不要涂到需要保留的正文。")
                .font(.subheadline)
                .foregroundStyle(Color.scanMuted)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.88))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var importPanel: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.scanAccent)
            Text("导入需要处理的图片")
                .font(.headline)
            HStack(spacing: 10) {
                PhotosPicker(selection: $selectedItem, matching: .images) {
                    Label("相册", systemImage: "photo")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)

                Button {
                    showFileImporter = true
                } label: {
                    Label("文件", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    showCamera = true
                } label: {
                    Label("拍摄", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .background(Color.white.opacity(0.88))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func editor(_ image: UIImage) -> some View {
        GeometryReader { geometry in
            let fitted = aspectFit(image.size, in: geometry.size)
            ZStack {
                Color.black.opacity(0.04)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: fitted.width, height: fitted.height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .allowsHitTesting(false)

                Canvas { context, size in
                    for stroke in strokes {
                        context.stroke(
                            path(for: stroke.points, in: size),
                            with: .color(.white.opacity(0.78)),
                            style: StrokeStyle(
                                lineWidth: stroke.widthFraction * min(size.width, size.height),
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                    }
                    if !currentPoints.isEmpty {
                        context.stroke(
                            path(for: currentPoints, in: size),
                            with: .color(.white.opacity(0.90)),
                            style: StrokeStyle(
                                lineWidth: currentWidthFraction * min(size.width, size.height),
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                    }
                }
                .frame(width: fitted.width, height: fitted.height)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let point = CGPoint(
                                x: min(max(value.location.x / fitted.width, 0), 1),
                                y: min(max(value.location.y / fitted.height, 0), 1)
                            )
                            if currentPoints.isEmpty {
                                currentWidthFraction = min(0.20, max(0.01, brushSize / min(fitted.width, fitted.height)))
                                currentPoints = [point]
                            } else if let last = currentPoints.last {
                                let dx = point.x - last.x
                                let dy = point.y - last.y
                                if sqrt(dx * dx + dy * dy) > 0.002 {
                                    currentPoints.append(point)
                                }
                            }
                        }
                        .onEnded { _ in
                            guard !currentPoints.isEmpty else { return }
                            strokes.append(BrushStroke(points: currentPoints, widthFraction: currentWidthFraction))
                            currentPoints = []
                        }
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.black.opacity(0.08), lineWidth: 1)
            }
        }
        .frame(height: 430)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var brushControls: some View {
       VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "paintbrush.pointed.fill")
                    .foregroundStyle(.teal)
                Slider(value: $brushSize, in: 8...70, step: 1)
                Text("\(Int(brushSize))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
            }
            HStack(spacing: 12) {
                Button {
                    if !strokes.isEmpty { strokes.removeLast() }
                } label: {
                    Label("撤销", systemImage: "arrow.uturn.backward")
                }
                .disabled(strokes.isEmpty)

                Button {
                    strokes.removeAll()
                    currentPoints.removeAll()
                } label: {
                    Label("清空涂抹", systemImage: "trash")
                }
                .disabled(strokes.isEmpty)

                Spacer()

                Button {
                    replaceImage()
                } label: {
                    Label("换图", systemImage: "photo.on.rectangle")
                }
            }
            .font(.subheadline)
            .buttonStyle(.bordered)
        }
        .padding(14)
        .background(Color.white.opacity(0.9))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var actionButtons: some View {
        Button {
            applyRemoval()
        } label: {
            Label("开始去除", systemImage: "wand.and.stars")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .tint(.teal)
        .disabled(strokes.isEmpty || isProcessing)
    }

    private func resultActions(_ url: URL) -> some View {
        VStack(spacing: 10) {
            ShareLink(item: url) {
                Label("分享处理结果", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            Button {
                saveToPhotos()
            } label: {
                Label("保存到照片", systemImage: "photo.badge.arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.86))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func path(for points: [CGPoint], in size: CGSize) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
        if points.count == 1 {
            let radius = max(1, brushSize / 2)
            path.addEllipse(in: CGRect(
                x: first.x * size.width - radius,
                y: first.y * size.height - radius,
                width: radius * 2,
                height: radius * 2
            ))
            return path
        }
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
        }
        return path
    }

    private func aspectFit(_ imageSize: CGSize, in container: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return .zero
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    private func loadPhoto() {
        guard let selectedItem else { return }
        isProcessing = true
        Task {
            do {
                guard let data = try await selectedItem.loadTransferable(type: Data.self),
                      let loaded = UIImage(data: data) else {
                    throw WatermarkRemovalError.invalidImage
                }
                await MainActor.run { assign(loaded) }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func loadFile(_ url: URL) {
        isProcessing = true
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            guard let loaded = UIImage(data: data) else { throw WatermarkRemovalError.invalidImage }
            assign(loaded)
        } catch {
            isProcessing = false
            errorMessage = error.localizedDescription
        }
    }

    private func assign(_ loaded: UIImage) {
        image = loaded
        selectedItem = nil
        resultURL = nil
        strokes.removeAll()
        currentPoints.removeAll()
        isProcessing = false
    }

    private func replaceImage() {
        image = nil
        resultURL = nil
        strokes.removeAll()
        currentPoints.removeAll()
    }

    private func applyRemoval() {
        guard let image, !strokes.isEmpty else {
            errorMessage = WatermarkRemovalError.emptyMask.localizedDescription
            return
        }
        let requestedStrokes = strokes.map {
            WatermarkRemovalStroke(points: $0.points, widthFraction: $0.widthFraction)
        }
        isProcessing = true
        Task {
            do {
                let output = try await Task.detached(priority: .userInitiated) {
                    try WatermarkRemovalService.remove(from: image, strokes: requestedStrokes)
                }.value
                guard let data = output.jpegData(compressionQuality: 0.95) else {
                    throw WatermarkRemovalError.processingFailed
                }
                let url = PDFService.exportsDirectory()
                    .appendingPathComponent("去水印-\(String(UUID().uuidString.prefix(8))).jpg")
                try data.write(to: url, options: .atomic)
                await MainActor.run {
                    self.image = output
                    resultURL = url
                    strokes.removeAll()
                    currentPoints.removeAll()
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func saveToPhotos() {
        guard let image else {
            errorMessage = "没有可保存的处理结果。"
            return
        }
        isProcessing = true
        Task {
            do {
                try await PhotoLibraryService.save([image])
                await MainActor.run { isProcessing = false }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
