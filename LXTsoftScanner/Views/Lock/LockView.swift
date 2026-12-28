import SwiftUI

struct LockView: View {
    @EnvironmentObject private var lockService: AppLockService
    @State private var pin = ""
    @State private var errorMessage = ""
    @State private var hasTriedBiometrics = false

    var body: some View {
        ZStack {
            ScanBackground()
            VStack(spacing: 24) {
                Image(systemName: "doc.text.viewfinder")
                    .font(.system(size: 58, weight: .light))
                    .foregroundStyle(Color.scanAccent)
                    .padding(24)
                    .background(Color.white.opacity(0.82))
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))

                VStack(spacing: 6) {
                    Text("LXTsoft全能扫描")
                        .font(.title2.bold())
                        .foregroundStyle(Color.scanInk)
                    Text("本地资料已锁定")
                        .foregroundStyle(Color.scanMuted)
                }

                SecureField("输入 4–8 位数字密码", text: $pin)
                    .keyboardType(.numberPad)
                    .textContentType(.password)
                    .multilineTextAlignment(.center)
                    .font(.title3.monospacedDigit())
                    .padding(16)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 42)

                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Button {
                    guard lockService.verify(pin: pin) else {
                        errorMessage = "密码不正确"
                        pin = ""
                        return
                    }
                    errorMessage = ""
                } label: {
                    Text("解锁")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.scanAccent)
                .padding(.horizontal, 42)

                if lockService.biometryAvailable {
                    Button {
                        Task {
                            let success = await lockService.unlockWithBiometrics()
                            if !success { errorMessage = "生物识别未通过，可输入密码解锁" }
                        }
                    } label: {
                        Label("使用\(lockService.biometryTitle)", systemImage: "faceid")
                    }
                    .foregroundStyle(Color.scanAccentDark)
                }
            }
            .padding(.vertical, 50)
        }
        .task {
            guard !hasTriedBiometrics else { return }
            hasTriedBiometrics = true
            _ = await lockService.unlockWithBiometrics()
        }
    }
}

struct DocumentLockGateView: View {
    @EnvironmentObject private var lockService: AppLockService
    let document: ScanDocument
    @State private var pin = ""
    @State private var errorMessage = ""

    var body: some View {
        ZStack {
            ScanBackground()
            VStack(spacing: 22) {
                Image(systemName: "lock.doc.fill")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(Color.scanAccent)
                    .frame(width: 96, height: 96)
                    .background(Color.white.opacity(0.86))
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                VStack(spacing: 6) {
                    Text(document.title)
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    Text("此文档已单独锁定")
                        .font(.subheadline)
                        .foregroundStyle(Color.scanMuted)
                }
                SecureField("输入 App 密码", text: $pin)
                    .keyboardType(.numberPad)
                    .textContentType(.password)
                    .multilineTextAlignment(.center)
                    .font(.title3.monospacedDigit())
                    .padding(16)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 38)
                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button {
                    if !lockService.unlockDocument(document.id, pin: pin) {
                        errorMessage = "密码不正确"
                        pin = ""
                    } else {
                        errorMessage = ""
                    }
                } label: {
                    Text("解锁文档")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.scanAccent)
                .padding(.horizontal, 38)

                if lockService.biometryAvailable {
                    Button {
                        Task {
                            if !(await lockService.unlockDocumentWithBiometrics(document.id)) {
                                errorMessage = "生物识别未通过，可输入密码解锁"
                            }
                        }
                    } label: {
                        Label("使用\(lockService.biometryTitle)", systemImage: "faceid")
                    }
                    .foregroundStyle(Color.scanAccentDark)
                }
            }
            .padding(24)
        }
        .navigationTitle("锁定文档")
        .navigationBarTitleDisplayMode(.inline)
    }
}
