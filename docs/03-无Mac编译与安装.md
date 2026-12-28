# 无 Mac 编译与个人安装

## 前置条件

- 一个 GitHub 账号（私有仓库即可）
- 一个可以登录 App Store 的 Apple ID
- Windows 10/11 电脑和 USB 数据线
- iPhone 已开启开发者模式

## 云端编译

1. 在 GitHub 新建私有仓库，例如 `LXTsoftScanner`。
2. 将本目录全部文件上传到仓库默认分支。
3. 进入 Actions → `Build unsigned IPA` → Run workflow。
4. 构建完成后下载 `LXTsoftScanner-unsigned-ipa`。
5. 解压得到 `LXTsoftScanner-unsigned.ipa`。

## Windows 个人签名

1. 安装 [Sideloadly](https://sideloadly.io/) 或 AltStore。
2. 连接 iPhone，选择 unsigned IPA。
3. 输入 Apple ID 并授权本地签名。
4. 开始安装，首次可能需要在 iPhone 上信任开发者证书。
5. 免费 Apple ID 签名通常 7 天到期，到期后重新签名；App 内文档默认会在更新安装时保留，仍建议定期导出备份。

## 手动 Xcode 构建（如以后使用 Mac）

```bash
python3 scripts/generate_xcode_project.py
xcodebuild -project LXTsoftScanner.xcodeproj \
  -scheme LXTsoftScanner \
  -configuration Release \
  -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO build
```

签名后真机安装不能跳过 Apple 开发者证书，这是 iOS 的系统限制，不是 App 功能限制。
