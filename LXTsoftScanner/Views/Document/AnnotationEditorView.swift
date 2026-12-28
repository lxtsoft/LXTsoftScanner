import SwiftUI

struct AnnotationEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let original: UIImage
    let page: ScanPage
    let onSave: ([InkStroke]) -> Void

    @State private var strokes: [InkStroke]
    @State private var currentStroke: InkStroke?
    @State private var selectedColor = "#D13C3C"
    @State private var lineWidth = 3.0
    private let renderedBase: UIImage

    init(original: UIImage, page: ScanPage, initialStrokes: [InkStroke], onSave: @escaping ([InkStroke]) -> Void) {
        self.original = original
        self.page = page
        self.onSave = onSave
        self.renderedBase = ImageProcessingService.render(
            page: page,
            original: original,
            maxDimension: 2400,
            includeAnnotations: false
        )
        _strokes = State(initialValue: initialStrokes)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    let fitted = aspectFit(size: renderedBase.size, in: proxy.size)
                    ZStack {
                        Image(uiImage: renderedBase)
                            .resizable()
                            .scaledToFit()
                            .frame(width: fitted.width, height: fitted.height)

                        Canvas { context, size in
                            for stroke in strokes + (currentStroke.map { [$0] } ?? []) {
                                guard stroke.points.count > 1 else { continue }
                                var path = Path()
                                let first = CGPoint(x: stroke.points[0].x * size.width, y: stroke.points[0].y * size.height)
                                path.move(to: first)
                                for point in stroke.points.dropFirst() {
                                    path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                                }
                                context.stroke(
                                    path,
                                    with: .color(Color(hex: stroke.colorHex)),
                                    style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round)
                                )
                            }
                        }
                        .frame(width: fitted.width, height: fitted.height)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let normalized = CGPoint(
                                        x: value.location.x / max(fitted.width, 1),
                                        y: value.location.y / max(fitted.height, 1)
                                    ).clampedUnit
                                    if currentStroke == nil {
                                        currentStroke = InkStroke(colorHex: selectedColor, width: lineWidth)
                                    }
                                    currentStroke?.points.append(normalized)
                                }
                                .onEnded { _ in
                                    if let currentStroke, currentStroke.points.count > 1 {
                                        strokes.append(currentStroke)
                                    }
                                    currentStroke = nil
                                }
                        )
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
                .background(Color.scanInk)

                HStack(spacing: 18) {
                    ForEach(["#D13C3C", "#1D6FB8", "#22936F", "#171717"], id: \.self) { color in
                        Button {
                            selectedColor = color
                        } label: {
                            Circle()
                                .fill(Color(hex: color))
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Circle().stroke(Color.white, lineWidth: selectedColor == color ? 3 : 0)
                                )
                        }
                    }
                    Slider(value: $lineWidth, in: 1...12)
                        .tint(.white)
                    Button {
                        if !strokes.isEmpty { strokes.removeLast() }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    Button {
                        strokes.removeAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(height: 70)
                .background(Color(red: 0.07, green: 0.10, blue: 0.09))
            }
            .navigationTitle("手写批注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(strokes)
                        dismiss()
                    }
                }
            }
        }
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
