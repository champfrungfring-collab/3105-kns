import Foundation
import Security
import SwiftUI
import UIKit

@MainActor
final class KeyAuthManager: ObservableObject {
    static let apiBase = AOVPatchService.knsSourceBaseURL
    private static let savedKeyName = "kns.license.key.v1"
    private static let savedDeviceName = "kns.license.device.v1"
    private static let savedRealUDIDName = "kns.license.realudid.v1"
    private static let savedUDIDSessionName = "kns.license.udid.sid.v1"
    private static let keychainService = "kns.license"

    @Published var isAuthorized = false
    @Published var isLoading = false
    @Published var hasRealUDID = false
    @Published var statusText = "เปิดลิงก์รับ UDID ก่อนใส่คีย์"
    @Published var deviceUDID = ""
    @Published var deviceKey = ""
    @Published var keyExpire = ""
    @Published var keyAmount = ""
    @Published var keyInput = ""

    private var hasStarted = false
    private var udidPollTask: Task<Void, Never>?

    func startVerificationIfNeeded() {
        guard !hasStarted, !isAuthorized else { return }
        hasStarted = true
        refreshDeviceID()
        guard hasRealUDID else {
            statusText = "กดลิงก์รับ UDID แล้วกดอนุญาต จากนั้นไปติดตั้งโปรไฟล์ที่ การตั้งค่า > ทั่วไป"
            return
        }
        continueAfterUDID()
    }

    func retryVerification() {
        guard !isAuthorized else { return }
        guard hasRealUDID else {
            statusText = "ต้องรับ UDID จากลิงก์ก่อนใส่คีย์"
            return
        }
        let key = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            statusText = "กรุณาใส่คีย์"
            return
        }
        activate(key)
    }

    func openUDIDLink() {
        guard !isAuthorized else { return }
        let sid = currentUDIDSession()
        guard let url = URL(string: Self.apiBase + "/getudid.php?sid=" + sid) else {
            statusText = "ที่อยู่ลิงก์รับ UDID ไม่ถูกต้อง"
            return
        }
        statusText = "กดอนุญาต แล้วไปที่ การตั้งค่า > ทั่วไป เพื่อติดตั้งโปรไฟล์"
        UIApplication.shared.open(url)
        startUDIDPolling()
    }

    func refreshUDIDIfNeeded() {
        guard !isAuthorized else { return }
        refreshDeviceID()
        guard !hasRealUDID else { return }
        checkUDIDSession()
    }

    func activate(_ rawKey: String) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        refreshDeviceID()
        guard !key.isEmpty else {
            statusText = "กรุณาใส่คีย์"
            return
        }
        guard hasRealUDID, !deviceUDID.isEmpty else {
            statusText = "ต้องรับ UDID จากลิงก์ก่อนใส่คีย์"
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
        statusText = hasRealUDID ? "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน" : "เปิดลิงก์รับ UDID ก่อนใส่คีย์"
    }

    private func continueAfterUDID() {
        let saved = loadSavedKey()
        keyInput = saved
        if !saved.isEmpty {
            activate(saved)
            return
        }
        resumeRememberedDevice()
    }

    private func resumeRememberedDevice() {
        guard hasRealUDID, !deviceUDID.isEmpty else {
            statusText = "เปิดลิงก์รับ UDID ก่อนใส่คีย์"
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
        if let saved = readKeychain(Self.savedRealUDIDName), !saved.isEmpty {
            deviceUDID = saved
            hasRealUDID = true
            return
        }
        hasRealUDID = false
        deviceUDID = ""
    }

    private func rememberRealUDID(_ udid: String) {
        let clean = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        writeKeychain(Self.savedRealUDIDName, clean)
        writeKeychain(Self.savedDeviceName, clean)
        deviceUDID = clean
        hasRealUDID = true
        udidPollTask?.cancel()
        udidPollTask = nil
    }

    private func currentUDIDSession() -> String {
        if let saved = readKeychain(Self.savedUDIDSessionName), !saved.isEmpty {
            return saved
        }
        let sid = UUID().uuidString.lowercased()
        writeKeychain(Self.savedUDIDSessionName, sid)
        return sid
    }

    private func startUDIDPolling() {
        udidPollTask?.cancel()
        udidPollTask = Task { [weak self] in
            for _ in 0..<40 {
                if Task.isCancelled { return }
                await self?.checkUDIDSession()
                if self?.hasRealUDID == true { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func checkUDIDSession() {
        guard !hasRealUDID else { return }
        let sid = readKeychain(Self.savedUDIDSessionName) ?? ""
        guard !sid.isEmpty else { return }
        var parts = URLComponents(string: Self.apiBase + "/api/udid/find")
        parts?.queryItems = [URLQueryItem(name: "sid", value: sid)]
        guard let url = parts?.url else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                guard let self, !self.hasRealUDID else { return }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (json["ready"] as? Bool) == true,
                      let udid = (json["udid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !udid.isEmpty else {
                    return
                }
                self.rememberRealUDID(udid)
                self.statusText = "รับ UDID แล้ว ใส่คีย์เพื่อเปิดใช้งาน"
                self.continueAfterUDID()
            }
        }.resume()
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
