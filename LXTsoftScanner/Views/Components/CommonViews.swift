import SwiftUI
import UIKit

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(Color.scanInk)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.scanMuted)
                }
            }
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.scanAccentDark)
            }
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Color.scanAccent)
                .frame(width: 92, height: 92)
                .background(Color.white.opacity(0.8))
                .clipShape(Circle())
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.scanInk)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.scanMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(.scanAccent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}

struct BusyOverlay: View {
    let title: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.24).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.scanAccent)
                Text(title)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

struct TagChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.scanAccentDark)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.scanAccent.opacity(0.10))
            .clipShape(Capsule())
    }
}

struct ErrorAlertModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.alert(
            "操作未完成",
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button("知道了", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "请重试。")
        }
    }
}

extension View {
    func errorAlert(_ message: Binding<String?>) -> some View {
        modifier(ErrorAlertModifier(message: message))
    }
}

struct PageThumbnailView: View {
    @EnvironmentObject private var store: DocumentStore
    let documentID: UUID
    let page: ScanPage
    var maxDimension: CGFloat = 500
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ZStack {
                    Color(.secondarySystemGroupedBackground)
                    ProgressView()
                }
            }
        }
        .task(id: "\(page.id)-\(page.hashValue)") {
            image = store.loadThumbnail(documentID: documentID, page: page)
        }
    }
}
