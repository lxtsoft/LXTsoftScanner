# LXTsoft全能扫描

iPhone 本地文档扫描应用源代码。最低 iOS 16.0，纯离线，无账号、广告、订阅或云同步。

## 本地目录

- `LXTsoftScanner.xcodeproj`：Xcode 工程
- `LXTsoftScanner/`：SwiftUI 源码与资源
- `docs/`：需求、功能矩阵、技术方案
- `scripts/`：工程生成、质量检查与 unsigned IPA 打包
- `.github/workflows/ios.yml`：GitHub Actions 云端编译

## 无 Mac 构建

1. 新建 GitHub 私有仓库并上传本项目。
2. 打开 Actions，运行 `Build unsigned IPA`。
3. 下载 artifact `LXTsoftScanner-unsigned-ipa`。
4. 在 Windows 上用 Sideloadly/AltStore 以个人 Apple ID 签名。
5. iPhone 开启开发者模式，安装后到“设置 → 通用 → VPN与设备管理”信任证书。

未签名 IPA 不能直接安装。App Store 分发不属于本项目首版范围。

## 参考素材

`I:\GPT\reference\` 中的样图只用于图像质量和 OCR 对照，不进入 App 资源包。

## 当前完成度

当前仓库是可编译性待云端验证的首版工程。核心扫描、裁角、滤镜、OCR、PDF、批注、水印、锁定和常用工具已实现；参考 IPA 中依赖专用模型、AR 标定或高保真 Office 排版引擎的入口，未用伪功能冒充，详见 `docs/01-需求与功能矩阵.md`。
