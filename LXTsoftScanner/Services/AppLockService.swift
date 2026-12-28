import Combine
import CryptoKit
import Foundation
import LocalAuthentication

@MainActor
final class AppLockService: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var isUnlocked: Bool
    @Published private(set) var unlockedDocumentIDs: Set<UUID> = []

    private let enabledKey = AppPreferenceKey.appLockEnabled
    private let hashKey = "appLockPINHash"
    private let saltKey = "appLockPINSalt"

    init() {
        let enabled = UserDefaults.standard.bool(forKey: enabledKey)
        isEnabled = enabled
        isUnlocked = !enabled
    }

    var biometryAvailable: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    var biometryTitle: String {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return "生物识别"
        }
        switch context.biometryType {
        case .faceID: return "面容 ID"
        case .touchID: return "触控 ID"
        default: return "生物识别"
        }
    }

    @discardableResult
    func setPIN(_ pin: String) -> Bool {
        guard pin.count >= 4, pin.count <= 8, pin.allSatisfy(\.isNumber) else { return false }
        let salt = UUID().uuidString
        let hash = hash(pin: pin, salt: salt)
        UserDefaults.standard.set(salt, forKey: saltKey)
        UserDefaults.standard.set(hash, forKey: hashKey)
        UserDefaults.standard.set(true, forKey: enabledKey)
        isEnabled = true
        isUnlocked = true
        return true
    }

    func verify(pin: String) -> Bool {
        guard verifyPIN(pin) else { return false }
        isUnlocked = true
        return true
    }

    func isDocumentUnlocked(_ documentID: UUID) -> Bool {
        !isEnabled || unlockedDocumentIDs.contains(documentID)
    }

    @discardableResult
    func unlockDocument(_ documentID: UUID, pin: String) -> Bool {
        guard verifyPIN(pin) else { return false }
        unlockedDocumentIDs.insert(documentID)
        isUnlocked = true
        return true
    }

    func lockDocument(_ documentID: UUID) {
        unlockedDocumentIDs.remove(documentID)
    }

    func unlockWithBiometrics() async -> Bool {
        guard biometryAvailable else { return false }
        let context = LAContext()
        context.localizedCancelTitle = "输入密码"
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "解锁 LXTsoft全能扫描"
            )
            if success { isUnlocked = true }
            return success
        } catch {
            return false
        }
    }

    func disable() {
        unlockedDocumentIDs.removeAll()
        UserDefaults.standard.set(false, forKey: enabledKey)
        UserDefaults.standard.removeObject(forKey: hashKey)
        UserDefaults.standard.removeObject(forKey: saltKey)
        isEnabled = false
        isUnlocked = true
    }

    func lock() {
        unlockedDocumentIDs.removeAll()
        if isEnabled { isUnlocked = false }
    }

    func unlockDocumentWithBiometrics(_ documentID: UUID) async -> Bool {
        guard biometryAvailable else { return false }
        let context = LAContext()
        context.localizedCancelTitle = "输入密码"
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "解锁受保护的扫描文档"
            )
            if success {
                unlockedDocumentIDs.insert(documentID)
                isUnlocked = true
            }
            return success
        } catch {
            return false
        }
    }

    private func verifyPIN(_ pin: String) -> Bool {
        guard
            let salt = UserDefaults.standard.string(forKey: saltKey),
            let stored = UserDefaults.standard.string(forKey: hashKey)
        else { return false }
        return hash(pin: pin, salt: salt) == stored
    }

    private func hash(pin: String, salt: String) -> String {
        let data = Data((salt + pin).utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
