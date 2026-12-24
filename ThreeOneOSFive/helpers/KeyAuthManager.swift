import Foundation
import SwiftUI
import UIKit

@MainActor
final class KeyAuthManager: ObservableObject {
    static let apiBase = AOVPatchService.knsSourceBaseURL
    private static let savedKeyName = "kns.license.key.v1"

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
        let saved = UserDefaults.standard.string(forKey: Self.savedKeyName) ?? ""
        keyInput = saved
        if saved.isEmpty {
            statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
            return
        }
        activate(saved)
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
                UserDefaults.standard.set(key, forKey: Self.savedKeyName)
                self.deviceKey = key
                self.keyInput = key
                self.keyExpire = (json["expire_at"] as? String) ?? ""
                self.isAuthorized = true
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
        UserDefaults.standard.removeObject(forKey: Self.savedKeyName)
        deviceKey = ""
        keyExpire = ""
        keyInput = ""
        isAuthorized = false
        hasStarted = true
        statusText = "ใส่คีย์ที่ได้รับจากร้านเพื่อเปิดใช้งาน"
    }

    private func refreshDeviceID() {
        if let vendor = UIDevice.current.identifierForVendor?.uuidString, !vendor.isEmpty {
            deviceUDID = vendor
        }
    }
}
