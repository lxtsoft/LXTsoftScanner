import SwiftUI

struct ToolsView: View {
    var body: some View {
        ZStack {
            ScanBackground()
            ScrollView {
                VStack(spacing: 20) {
                    header
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        NavigationLink {
                            PDFToolsView()
                        } label: {
                            ToolCard(
                                icon: "doc.on.doc",
                                title: "PDF 工具",
                                subtitle: "合并 · 拆分 · 页面提取",
                                color: .red
                            )
                        }

                        NavigationLink {
                            ImageDocumentToolView()
                        } label: {
                            ToolCard(
                                icon: "photo.stack",
                                title: "图片转 PDF",
                                subtitle: "多图排版 · 本地生成",
                                color: .blue
                            )
                        }

                        NavigationLink {
                            LongImageToolView()
                        } label: {
                            ToolCard(
                                icon: "rectangle.portrait.and.arrow.right",
                                title: "拼长图",
                                subtitle: "聊天记录 · 网页截图",
                                color: .orange
                            )
                        }

                        NavigationLink {
                            IDCardToolView()
                        } label: {
                            ToolCard(
                                icon: "person.text.rectangle",
                                title: "证件复印",
                                subtitle: "正反面 · A4 合成",
                                color: .green
                            )
                        }

                        NavigationLink {
                            BarcodeReaderView()
                        } label: {
                            ToolCard(
                                icon: "qrcode.viewfinder",
                                title: "扫码识别",
                                subtitle: "二维码 · 条形码",
                                color: .purple
                            )
                        }

                        NavigationLink {
                            BookSplitToolView()
                        } label: {
                            ToolCard(
                                icon: "book.closed",
                                title: "书籍拆分",
                                subtitle: "跨页拆成两张",
                                color: .brown
                            )
                        }
                    }

                    privacyNote
                }
                .padding(18)
            }
        }
        .navigationTitle("工具")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 28))
                .foregroundStyle(Color.scanAccentDark)
                .frame(width: 64, height: 64)
                .background(Color.scanAccent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text("本地文档工具箱")
                    .font(.title3.bold())
                    .foregroundStyle(Color.scanInk)
                Text("不登录、不上传，处理结果保存在本机")
                    .font(.caption)
                    .foregroundStyle(Color.scanMuted)
            }
            Spacer()
        }
        .padding(16)
        .background(Color.white.opacity(0.84))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield")
                .foregroundStyle(Color.scanAccent)
            Text("所有图像处理、OCR 和 PDF 操作均使用 iPhone 本机能力。App 不包含联网 SDK，不会上传文档。")
                .font(.caption)
                .foregroundStyle(Color.scanMuted)
            Spacer()
        }
        .padding(14)
        .background(Color.scanAccent.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct ToolCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 50, height: 50)
                .background(color.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.scanInk)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Color.scanMuted)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 12, x: 0, y: 6)
    }
}
