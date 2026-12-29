import SwiftUI

struct CropEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let original: UIImage
    let onApply: (CropQuad) -> Void
    @State private var quad: CropQuad

    init(original: UIImage, initialQuad: CropQuad, onApply: @escaping (CropQuad) -> Void) {
        self.original = original
        self.onApply = onApply
        _quad = State(initialValue: initialQuad)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.scanInk.ignoresSafeArea()
                GeometryReader { proxy in
                    let fitted = aspectFit(size: original.size, in: proxy.size)
                    ZStack {
                        Image(uiImage: original)
                            .resizable()
                            .scaledToFill()
                            .frame(width: fitted.width, height: fitted.height)
                            .clipped()

                        Path { path in
                            path.move(to: point(quad.topLeft, in: fitted.size))
                            path.addLine(to: point(quad.topRight, in: fitted.size))
                            path.addLine(to: point(quad.bottomRight, in: fitted.size))
                            path.addLine(to: point(quad.bottomLeft, in: fitted.size))
                            path.closeSubpath()
                        }
                        .stroke(Color.scanAccent, style: StrokeStyle(lineWidth: 3, lineJoin: .round))

                        cornerHandle(.topLeft, in: fitted.size)
                        cornerHandle(.topRight, in: fitted.size)
                        cornerHandle(.bottomLeft, in: fitted.size)
                        cornerHandle(.bottomRight, in: fitted.size)
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .coordinateSpace(name: "cropCanvas")
                }
                .padding(26)
            }
            .navigationTitle("手动裁角")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("自动") {
                        if let detected = AutoCropService.detectQuad(in: original) {
                            quad = detected
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        onApply(quad.clamped())
                        dismiss()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("重置四角") { quad = .full }
                }
            }
        }
    }

    private func cornerHandle(_ corner: CropCorner, in size: CGSize) -> some View {
        let location: CGPoint
        switch corner {
        case .topLeft: location = point(quad.topLeft, in: size)
        case .topRight: location = point(quad.topRight, in: size)
        case .bottomLeft: location = point(quad.bottomLeft, in: size)
        case .bottomRight: location = point(quad.bottomRight, in: size)
        }

        return Circle()
            .fill(Color.white)
            .overlay(Circle().stroke(Color.scanAccent, lineWidth: 3))
            .frame(width: 30, height: 30)
            .shadow(color: .black.opacity(0.24), radius: 5)
            .position(location)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("cropCanvas"))
                    .onChanged { value in
                        let normalized = CGPoint(
                            x: value.location.x / max(size.width, 1),
                            y: value.location.y / max(size.height, 1)
                        ).clampedUnit
                        switch corner {
                        case .topLeft: quad.topLeft = normalized
                        case .topRight: quad.topRight = normalized
                        case .bottomLeft: quad.bottomLeft = normalized
                        case .bottomRight: quad.bottomRight = normalized
                        }
                    }
            )
    }

    private func point(_ normalized: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
    }

    private func aspectFit(size: CGSize, in bounds: CGSize) -> CGRect {
        let scale = min(bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
        let output = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(
            x: (bounds.width - output.width) / 2,
            y: (bounds.height - output.height) / 2,
            width: output.width,
            height: output.height
        )
    }
}

private enum CropCorner {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}
