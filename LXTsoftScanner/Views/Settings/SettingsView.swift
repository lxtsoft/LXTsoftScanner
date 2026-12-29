import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: DocumentStore
    @AppStorage(AppPreferenceKey.defaultFilter) private var defaultFilterRaw = ScanFilter.smartHD.rawValue
    @AppStorage(AppPreferenceKey.defaultPaper) private var defaultPaperRaw = PDFPaperSize.a4.rawValue
    @AppStorage(AppPreferenceKey.imageQuality) private var imageQuality = 0.90
    @State private var showPrivacy = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            ScanBackground()
            Form {
                Section {
                    HStack(spacing: 16) {
                        Image(systemName: "doc.text.viewfinder")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Color.scanAccentDark)
                            .frame(width: 64, height: 64)
                            .background(Color.scanAccent.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("LXTsoft全能扫描")
                                .font(.headline)
                            Text("纯本地扫描 · 版本 \(appVersion)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 5)
                }

                Section("扫描与输出") {
                    Picker("默认滤镜", selection: $defaultFilterRaw) {
                        ForEach(ScanFilter.allCases) { filter in
                            Text(filter.title).tag(filter.rawValue)
                        }
                    }
                    Picker("PDF 纸张", selection: $defaultPaperRaw) {
                        ForEach(PDFPaperSize.allCases) { paper in
                            Text(paper.title).tag(paper.rawValue)
                        }
                    }
                    HStack {
                        Text("JPEG 质量")
                        Slider(value: $imageQuality, in: 0.75...0.95, step: 0.01)
                        Text("\(Int(imageQuality * 100))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Section("隐私与安全") {
                    Button("隐私说明") { showPrivacy = true }
                }

                Section("存储") {
                    HStack {
                        Text("资料库占用")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: store.storageBytes(), countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("文档数量")
                        Spacer()
                        Text("\(store.documents.count)")
                            .foregroundStyle(.secondary)
                    }
                    Button("清理导出缓存") {
                        store.clearExportCache()
                    }
                    .foregroundStyle(.red)
                }

                Section("关于") {
                    HStack {
                        Text("Bundle ID")
                        Spacer()
                        Text("com.lxtsoft.scanner")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("最低系统")
                        Spacer()
                        Text("iOS 16.0")
                            .foregroundStyle(.secondary)
                    }
                    Text("本 App 不包含账号、广告、订阅、云同步或联网 SDK。扫描内容只保存在 iPhone 本地。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPrivacy) {
            PrivacyView()
        }
        .errorAlert($errorMessage)
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}

struct PrivacyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    privacyBlock(
                        icon: "iphone",
                        title: "仅在本机处理",
                        text: "相机画面、图片、OCR 文字、PDF 与设置均保存在当前 iPhone 的 App 沙盒内。"
                    )
                    privacyBlock(
                        icon: "wifi.slash",
                        title: "不联网",
                        text: "本工程不链接网络请求、广告、分析或第三方账号 SDK，飞行模式下可完成所有核心功能。"
                    )
                    privacyBlock(
                        icon: "person.crop.circle.badge.xmark",
                        title: "无需账号",
                        text: "没有注册、登录、订阅、会员、云同步或协作功能。"
                    )
                    privacyBlock(
                        icon: "trash",
                        title: "由你删除",
                        text: "可在文档页删除单页或整份文档；导出的文件可通过文件 App 自行管理。"
                    )
                    Text("参考产品仅用于比较扫描输出质量和交互范围，本 App 不包含其商标、代码或资源。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                .padding(20)
            }
            .navigationTitle("隐私说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func privacyBlock(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.scanAccent)
                .frame(width: 48, height: 48)
                .background(Color.scanAccent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 17))
    }
}
