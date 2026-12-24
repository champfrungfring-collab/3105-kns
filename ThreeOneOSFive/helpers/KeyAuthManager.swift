import Foundation
import Security
import SwiftUI
import UIKit

@MainActor
final class KeyAuthManager: ObservableObject {
    static let apiBase = AOVPatchService.knsSourceBaseURL
    private static let savedKeyName = "kns.license.key.v1"
    private static let savedDeviceName = "kns.license.device.v1"
    private static let keychainService = "kns.license"

    @Published var isAuthorized = false
    @Published var isLoading = false
    @Published var statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
    @Published var deviceUDID = ""
    @Published var deviceKey = ""
    @Published var keyExpire = ""
    @Published var keyAmount = ""
    @Published var keyInput = ""

    private var hasStarted = false

    func startVerificationIfNeeded() {
        guard !hasStarted, !isAuthorized else { return }
        hasStarted = true
        refreshDeviceID()
        let saved = loadSavedKey()
        keyInput = saved
        if !saved.isEmpty {
            activate(saved)
            return
        }
        resumeRememberedDevice()
    }

    func retryVerification() {
        guard !isAuthorized else { return }
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            statusText = "กรุณาใส่คีย์"
            return
        }
        activate(key)
    }

    func activate(_ rawKey: String) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        refreshDeviceID()
        guard !key.isEmpty else {
            statusText = "กรุณาใส่คีย์"
            return
        }
        guard !deviceUDID.isEmpty else {
            statusText = "อ่านรหัสเครื่องไม่ได้"
            return
        }
        isLoading = true
        statusText = "กำลังตรวจคีย์..."
        var parts = URLComponents(string: Self.apiBase + "/api/activate")
        parts?.queryItems = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "udid", value: deviceUDID),
            URLQueryItem(name: "model", value: UIDevice.current.model),
        ]
        guard let url = parts?.url else {
            isLoading = false
            statusText = "ที่อยู่เซิร์ฟเวอร์ไม่ถูกต้อง"
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if let error {
                    self.statusText = "เชื่อมเซิร์ฟเวอร์ไม่ได้: \(error.localizedDescription)"
                    return
                }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.statusText = "เซิร์ฟเวอร์ตอบกลับไม่ถูกต้อง"
                    return
                }
                let valid = (json["valid"] as? Bool) ?? false
                let message = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !valid {
                    self.isAuthorized = false
                    self.statusText = message.isEmpty ? "คีย์ใช้ไม่ได้" : message
                    return
                }
                self.remember(key: key, expireAt: (json["expire_at"] as? String) ?? "")
                self.statusText = "เปิดใช้คีย์สำเร็จ"
            }
        }.resume()
    }

    func copyKey() {
        let key = deviceKey.isEmpty ? keyInput : deviceKey
        if !key.isEmpty {
            UIPasteboard.general.string = key
        }
    }

    func copyUDID() {
        refreshDeviceID()
        if !deviceUDID.isEmpty {
            UIPasteboard.general.string = deviceUDID
        }
    }

    func logoutKey() {
        clearSavedKey()
        deviceKey = ""
        keyExpire = ""
        keyInput = ""
        isAuthorized = false
        hasStarted = true
        statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
    }

    private func resumeRememberedDevice() {
        guard !deviceUDID.isEmpty else {
            statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
            return
        }
        isLoading = true
        statusText = "กำลังตรวจเครื่องที่จำไว้..."
        var parts = URLComponents(string: Self.apiBase + "/api/status")
        parts?.queryItems = [URLQueryItem(name: "udid", value: deviceUDID)]
        guard let url = parts?.url else {
            isLoading = false
            statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                guard error == nil,
                      let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (json["udid_status"] as? String) == "approved",
                      let key = (json["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !key.isEmpty else {
                    self.statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
                    return
                }
                self.remember(key: key, expireAt: (json["expire_at"] as? String) ?? "")
                self.statusText = "จำเครื่องนี้ไว้แล้ว"
            }
        }.resume()
    }

    private func remember(key: String, expireAt: String) {
        saveKey(key)
        deviceKey = key
        keyInput = key
        keyExpire = expireAt
        isAuthorized = true
    }

    private func refreshDeviceID() {
        if let saved = readKeychain(Self.savedDeviceName), !saved.isEmpty {
            deviceUDID = saved
            return
        }
        let vendor = UIDevice.current.identifierForVendor?.uuidString.lowercased() ?? ""
        let generated = vendor.isEmpty ? UUID().uuidString.lowercased() : vendor
        writeKeychain(Self.savedDeviceName, generated)
        deviceUDID = generated
    }

    private func loadSavedKey() -> String {
        if let saved = readKeychain(Self.savedKeyName), !saved.isEmpty {
            return saved
        }
        let legacy = UserDefaults.standard.string(forKey: Self.savedKeyName) ?? ""
        if !legacy.isEmpty {
            saveKey(legacy)
        }
        return legacy
    }

    private func saveKey(_ key: String) {
        writeKeychain(Self.savedKeyName, key)
        UserDefaults.standard.set(key, forKey: Self.savedKeyName)
    }

    private func clearSavedKey() {
        deleteKeychain(Self.savedKeyName)
        UserDefaults.standard.removeObject(forKey: Self.savedKeyName)
    }

    private func readKeychain(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychain(_ account: String, _ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        var item = query
        attributes.forEach { item[$0.key] = $0.value }
        SecItemAdd(item as CFDictionary, nil)
    }

    private func deleteKeychain(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
