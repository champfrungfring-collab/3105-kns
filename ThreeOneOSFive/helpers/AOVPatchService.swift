import CryptoKit
import Foundation

struct AOVPatchTarget: Identifiable, Hashable {
    let id: String
    let badge: String
    let nameKey: String
    let bundleID: String
    let payloadResource: String
    let payloadExtension: String
    let payloadFilename: String

    static let aovVN = AOVPatchTarget(
        id: "com.garena.game.kgth",
        badge: "TH",
        nameKey: "patch_hack.game_aov_vn",
        bundleID: "com.garena.game.kgth",
        payloadResource: "CoreAssets",
        payloadExtension: "dat",
        payloadFilename: "HeroSkin_1.bytes"
    )

    static let allTargets: [AOVPatchTarget] = [.aovVN]
}

struct AOVTargetInspection: Equatable {
    let isInstalled: Bool
    let isApplied: Bool
    let matchedPaths: [String]
}

struct AOVPatchOutcome: Equatable {
    let targetBundleID: String
    let patchedPaths: [String]
}

struct AOVOnlineUpdateStatus: Equatable {
    enum Source: Equatable {
        case bundled
        case cachedOnline
    }

    let source: Source
    let versionLabel: String
    let updatedAt: Date?
    let lastCheckedAt: Date?
}

enum AOVOnlineSyncResult: Equatable {
    case upToDate(AOVOnlineUpdateStatus)
    case updated(AOVOnlineUpdateStatus)
    case disabled(AOVOnlineUpdateStatus)
    case failed(String, fallback: AOVOnlineUpdateStatus)
}

enum AOVOnlinePasswordCheckResult: Equatable {
    case valid
    case invalid(String)
    case networkError(String)
}

enum AOVPatchError: Error {
    case bundledPayloadMissing(String)
    case gameNotInstalled(String)
    case payloadTargetNotFound(String, String)
    case noBackupFound
    case patchEngine(PatchPackageError)
    case unexpected(String)

    func localizedDescription(language: AppLanguage) -> String {
        switch self {
        case .bundledPayloadMissing:
            return language.text("patch_hack.error_payload_missing")
        case .gameNotInstalled(let bundleID):
            return language.text("patch_hack.error_game_missing", bundleID)
        case .payloadTargetNotFound(_, let bundleID):
            return language.text("patch_hack.error_target_not_found", bundleID)
        case .noBackupFound:
            return language.text("patch_hack.error_no_backup")
        case .patchEngine(let error):
            return language.text(error.localizationKey)
        case .unexpected(let detail):
            return detail
        }
    }
}

enum AOVPatchService {
    static let projectID = UUID(uuidString: "A0F1F1C5-3105-4A07-9C2E-000000000001")!
    static let onlineUpdateEnabledKey = "aov_patch.online_update_enabled.v2"
    static let knsSourceBaseURL = "https://knstest.knsx.xyz"
    static let onlinePasswordCheckURLString =
        knsSourceBaseURL + "/api/check-online-pw"
    private static let maximumSearchDepth = 10

    private static let onlineLatestURL = URL(
        string: knsSourceBaseURL + "/api/source/latest"
    )!
    private static let onlineRawBaseURLString =
        knsSourceBaseURL + "/source/CoreAssets.dat"

    private static let cachedCommitKey = "aov_patch.online.commit_sha.v1"
    private static let cachedETagKey = "aov_patch.online.etag.v1"
    private static let cachedPlainSHAKey = "aov_patch.online.plain_sha256.v1"
    private static let bundledPlainSHAKey = "aov_patch.online.bundled_sha256.v1"
    private static let cachedUpdatedAtKey = "aov_patch.online.updated_at.v1"
    private static let lastCheckedAtKey = "aov_patch.online.last_checked_at.v1"
    private static let cachedBundleKey = "aov_patch.online.bundle_version.v1"

    static var isOnlineUpdateEnabled: Bool {
        UserDefaults.standard.bool(forKey: onlineUpdateEnabledKey)
    }

    static func verifyOnlineUpdatePassword(
        _ password: String,
        timeout: TimeInterval = 8.0
    ) async -> AOVOnlinePasswordCheckResult {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .invalid("กรุณากรอกรหัสผ่านอัปเดตออนไลน์")
        }
        guard let url = URL(string: onlinePasswordCheckURLString) else {
            return .networkError("ลิงก์ตรวจสอบรหัสผ่านไม่ถูกต้อง")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["pw": trimmed])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<500).contains(http.statusCode) else {
                return .networkError("เชื่อมต่อเซิร์ฟเวอร์ตรวจสอบรหัสผ่านไม่ได้")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .networkError("เซิร์ฟเวอร์ตอบกลับไม่ถูกต้อง")
            }
            let valid = (json["valid"] as? Bool) ?? false
            let msg = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if valid {
                return .valid
            }
            return .invalid(
                msg.isEmpty
                    ? "รหัสผ่านไม่ถูกต้อง"
                    : msg
            )
        } catch {
            return .networkError("เชื่อมต่อเซิร์ฟเวอร์ไม่สำเร็จ: \(error.localizedDescription)")
        }
    }

    static func currentPayloadStatus(target: AOVPatchTarget = .aovVN) -> AOVOnlineUpdateStatus {
        reconcileBundledCacheIfNeeded(target: target)
        let defaults = UserDefaults.standard
        let lastChecked = defaults.object(forKey: lastCheckedAtKey) as? Date

        if isOnlineUpdateEnabled,
           let cachedURL = cachedOnlineAssetURL(target: target),
           FileManager.default.fileExists(atPath: cachedURL.path),
           let cachedSHA = defaults.string(forKey: cachedPlainSHAKey),
           !cachedSHA.isEmpty {
            let commitShort = defaults.string(forKey: cachedCommitKey).map { String($0.prefix(7)) }
            let label = commitShort ?? String(cachedSHA.prefix(8))
            let updatedAt = defaults.object(forKey: cachedUpdatedAtKey) as? Date
            return AOVOnlineUpdateStatus(
                source: .cachedOnline,
                versionLabel: label,
                updatedAt: updatedAt,
                lastCheckedAt: lastChecked
            )
        }

        let bundledLabel = (try? bundledPlainSHA256(target: target)).map { String($0.prefix(8)) } ?? "local"
        return AOVOnlineUpdateStatus(
            source: .bundled,
            versionLabel: bundledLabel,
            updatedAt: nil,
            lastCheckedAt: lastChecked
        )
    }

    static func clearOnlineCache(target: AOVPatchTarget = .aovVN) {
        if let url = cachedOnlineAssetURL(target: target) {
            try? FileManager.default.removeItem(at: url)
        }
        for slot in extraPayloadSlots {
            if let url = cachedOnlineSlotURL(slot.resource) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: cachedCommitKey)
        defaults.removeObject(forKey: cachedETagKey)
        defaults.removeObject(forKey: cachedPlainSHAKey)
        defaults.removeObject(forKey: cachedUpdatedAtKey)
        defaults.removeObject(forKey: cachedBundleKey)
    }

    static func syncOnlinePayload(
        target: AOVPatchTarget = .aovVN,
        force: Bool = false,
        timeout: TimeInterval = 5.0
    ) async -> AOVOnlineSyncResult {
        await OnlineSyncCoordinator.shared.run(target: target, force: force, timeout: timeout)
    }

    static func inspect(target: AOVPatchTarget = .aovVN) -> AOVTargetInspection {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--simulate-aov-ready") {
            let receiptExists = DevicePatchService.latestReceipt(projectID: projectID) != nil
            return AOVTargetInspection(
                isInstalled: true,
                isApplied: receiptExists,
                matchedPaths: ["Documents/Resources/IFix/HeroSkin_1.bytes"]
            )
        }
#endif
        let applied = DevicePatchService.latestReceipt(projectID: projectID) != nil
        guard let containerPath = ContainerStore.resolveAppContainerPath(bundleID: target.bundleID),
              ContainerStore.isApplicationContainerPath(containerPath) else {
            return AOVTargetInspection(isInstalled: false, isApplied: applied, matchedPaths: [])
        }
        let containerURL = PatchPathValidator.canonicalFileURL(
            URL(fileURLWithPath: containerPath, isDirectory: true)
        )
        let paths = findPayloadRelativePaths(in: containerURL, filename: target.payloadFilename)
        return AOVTargetInspection(isInstalled: true, isApplied: applied, matchedPaths: paths)
    }

    static func apply(target: AOVPatchTarget = .aovVN) throws -> AOVPatchOutcome {
        let loaded = try loadActiveEncryptedPayload(target: target)
        let encryptedData = loaded.encryptedData
        let payloadSourceLabel = loaded.status.source == .cachedOnline
            ? "online(\(loaded.status.versionLabel))"
            : "bundled(\(loaded.status.versionLabel))"

        let payloadData: Data
        do {
            payloadData = try decryptBundledAsset(encryptedData)
        } catch {
            if loaded.status.source == .cachedOnline {
                clearOnlineCache(target: target)
            }
            throw AOVPatchError.unexpected(error.localizedDescription)
        }

        guard let containerPath = ContainerStore.resolveAppContainerPath(bundleID: target.bundleID),
              ContainerStore.isApplicationContainerPath(containerPath) else {
            throw AOVPatchError.gameNotInstalled(target.bundleID)
        }

        let containerURL = PatchPathValidator.canonicalFileURL(
            URL(fileURLWithPath: containerPath, isDirectory: true)
        )

        if let existingReceipt = DevicePatchService.latestReceipt(projectID: projectID) {
            do {
                try DevicePatchService.restore(receipt: existingReceipt, allowChangedTargets: true)
                log("aov-patch: restored previous backup before re-applying \(target.payloadFilename)")
            } catch let error as PatchPackageError {
                throw AOVPatchError.patchEngine(error)
            } catch {
                throw AOVPatchError.unexpected(error.localizedDescription)
            }
        }

        let matchedPaths = findPayloadRelativePaths(in: containerURL, filename: target.payloadFilename)
        guard !matchedPaths.isEmpty else {
            log("aov-patch: no \(target.payloadFilename) found inside \(target.bundleID)")
            throw AOVPatchError.payloadTargetNotFound(target.payloadFilename, target.bundleID)
        }

        var rules = matchedPaths.map { relativePath in
            PatchRule(
                bundleID: target.bundleID,
                relativePath: relativePath,
                replacementFilename: target.payloadFilename,
                replacementData: payloadData
            )
        }
        for slot in extraPayloadSlots {
            guard let extraPayload = try loadActiveExtraPayload(slot: slot) else {
                log("aov-patch: no bundled \(slot.resource).dat")
                continue
            }
            let extraPaths = findPayloadRelativePaths(in: containerURL, filename: slot.filename)
            if extraPaths.isEmpty {
                log("aov-patch: no \(slot.filename) found inside \(target.bundleID)")
            } else {
                for relativePath in extraPaths {
                    rules.append(
                        PatchRule(
                            bundleID: target.bundleID,
                            relativePath: relativePath,
                            replacementFilename: slot.filename,
                            replacementData: extraPayload
                        )
                    )
                }
                log("aov-patch: queued \(slot.filename) (\(extraPayload.count) bytes) -> \(extraPaths.joined(separator: ", "))")
            }
        }

        let project = PatchProject(
            id: projectID,
            name: "Patch Hack — AOV ESP",
            author: "3105",
            isPrivate: false,
            bundleIdentifiers: [target.bundleID],
            directories: [],
            rules: rules
        )

        do {
            _ = try DevicePatchService.apply(project: project)
            try writeBoundUDID(into: containerURL)
            log("aov-patch: applied \(target.payloadFilename) [\(payloadSourceLabel)] (\(payloadData.count) bytes) -> \(matchedPaths.joined(separator: ", "))")
            return AOVPatchOutcome(targetBundleID: target.bundleID, patchedPaths: rules.map { $0.relativePath })
        } catch let error as PatchPackageError {
            log("aov-patch: apply failed (\(error))")
            throw AOVPatchError.patchEngine(error)
        } catch {
            log("aov-patch: apply failed (\(error.localizedDescription))")
            throw AOVPatchError.unexpected(error.localizedDescription)
        }
    }

    static func restore() throws {
        guard let receipt = DevicePatchService.latestReceipt(projectID: projectID) else {
            throw AOVPatchError.noBackupFound
        }
        do {
            try DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
            if let containerPath = ContainerStore.resolveAppContainerPath(bundleID: AOVPatchTarget.aovVN.bundleID) {
                let udidURL = URL(fileURLWithPath: containerPath, isDirectory: true)
                    .appendingPathComponent("Documents/kns_udid.txt")
                try? FileManager.default.removeItem(at: udidURL)
            }
            log("aov-patch: restored original HeroSkin_1.bytes backup")
        } catch let error as PatchPackageError {
            log("aov-patch: restore failed (\(error))")
            throw AOVPatchError.patchEngine(error)
        } catch {
            log("aov-patch: restore failed (\(error.localizedDescription))")
            throw AOVPatchError.unexpected(error.localizedDescription)
        }
    }

    private static func writeBoundUDID(into containerURL: URL) throws {
        let udid = KeyAuthManager.boundUDID()
        guard udid.count >= 8 else {
            throw AOVPatchError.unexpected("ไม่พบ UDID ที่ผูกคีย์")
        }
        let dir = containerURL.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try udid.write(to: dir.appendingPathComponent("kns_udid.txt"), atomically: true, encoding: .utf8)
    }

    static func findPayloadRelativePaths(
        in containerRoot: URL,
        filename: String,
        fileManager: FileManager = .default
    ) -> [String] {
        let documentsURL = containerRoot.appendingPathComponent("Documents", isDirectory: true)
        let inDocuments = scanDirectory(
            documentsURL,
            relativeTo: containerRoot,
            filename: filename,
            fileManager: fileManager
        )
        if !inDocuments.isEmpty {
            return inDocuments
        }
        return scanDirectory(
            containerRoot,
            relativeTo: containerRoot,
            filename: filename,
            skipTopLevelNames: ["tmp", ".Trash", "SystemData"],
            fileManager: fileManager
        )
    }

    private static func scanDirectory(
        _ directoryURL: URL,
        relativeTo containerRoot: URL,
        filename: String,
        skipTopLevelNames: Set<String> = [],
        fileManager: FileManager
    ) -> [String] {
        let rootPath = PatchPathValidator.canonicalFileURL(containerRoot).path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var results: [String] = []
        var seen = Set<String>()

        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        for case let candidateURL as URL in enumerator {
            if enumerator.level > maximumSearchDepth {
                enumerator.skipDescendants()
                continue
            }
            if !skipTopLevelNames.isEmpty,
               enumerator.level == 1,
               skipTopLevelNames.contains(candidateURL.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }

            guard let values = try? candidateURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ) else {
                continue
            }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true,
                  candidateURL.lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame else {
                continue
            }

            let canonicalPath = PatchPathValidator.canonicalFileURL(candidateURL).path
            guard canonicalPath.hasPrefix(rootPrefix) else { continue }
            let rawRelative = String(canonicalPath.dropFirst(rootPrefix.count))
            guard let canonicalRelative = try? PatchPathValidator.canonicalRelativePath(rawRelative),
                  seen.insert(canonicalRelative).inserted else {
                continue
            }
            results.append(canonicalRelative)
        }

        return results.sorted()
    }

    private static let assetMask: [UInt8] = [
        0xB0, 0x38, 0x3E, 0x9D, 0xE8, 0xD7, 0xA9, 0xD3,
        0x80, 0x8C, 0x93, 0xF5, 0x48, 0x5D, 0x5F, 0x57,
        0x42, 0x4A, 0xD7, 0x68, 0x4C, 0xCF, 0xF8, 0x58,
        0x3D, 0x52, 0xCC, 0x64, 0x12, 0x83, 0xF3, 0x78
    ]

    private static let assetPart: [UInt8] = [
        0xCD, 0x76, 0x5E, 0x64, 0xCA, 0x21, 0x91, 0x59,
        0x4F, 0x85, 0x9F, 0x12, 0xA2, 0xAA, 0xCF, 0x3D,
        0x3A, 0x99, 0x91, 0xBC, 0xD6, 0xDD, 0x96, 0x8C,
        0x18, 0x2A, 0x8A, 0x8E, 0x08, 0x8F, 0x82, 0xBD
    ]

    private static func decryptBundledAsset(_ encryptedData: Data) throws -> Data {
        let keyBytes = zip(assetMask, assetPart).map(^)
        let key = SymmetricKey(data: Data(keyBytes))
        let sealedBox = try AES.GCM.SealedBox(combined: encryptedData)
        return try AES.GCM.open(
            sealedBox,
            using: key,
            authenticating: Data("3105.CoreAssets.v1".utf8)
        )
    }

    private static func bundledAssetURL(target: AOVPatchTarget) -> URL? {
        Bundle.main.url(forResource: target.payloadResource, withExtension: target.payloadExtension)
    }

    private struct ExtraPayloadSlot {
        let slot: Int
        let resource: String
        let filename: String
    }

    private static let extraPayloadSlots = [
        ExtraPayloadSlot(slot: 2, resource: "CoreAssets2", filename: "HeroSkin_2.bytes"),
        ExtraPayloadSlot(slot: 3, resource: "CoreAssets3", filename: "HeroSkin_3.bytes"),
        ExtraPayloadSlot(slot: 4, resource: "CoreAssets4", filename: "HeroSkin_4.bytes"),
    ]

    private static func cachedOnlineSlotURL(_ resource: String) -> URL? {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return nil
        }
        return appSupport
            .appendingPathComponent("3105", isDirectory: true)
            .appendingPathComponent("OnlinePayload", isDirectory: true)
            .appendingPathComponent("\(resource).dat", isDirectory: false)
    }

    private static func loadActiveExtraPayload(slot: ExtraPayloadSlot) throws -> Data? {
        if isOnlineUpdateEnabled,
           let cachedURL = cachedOnlineSlotURL(slot.resource),
           FileManager.default.fileExists(atPath: cachedURL.path),
           let cached = try? Data(contentsOf: cachedURL, options: .mappedIfSafe),
           let plain = try? decryptBundledAsset(cached) {
            return plain
        }
        guard let url = Bundle.main.url(forResource: slot.resource, withExtension: "dat") else {
            return nil
        }
        let encrypted = try Data(contentsOf: url, options: .mappedIfSafe)
        return try decryptBundledAsset(encrypted)
    }

    private static func cachedOnlineAssetURL(target: AOVPatchTarget) -> URL? {
        cachedOnlineSlotURL(target.payloadResource)
    }

    private static func bundledPlainSHA256(target: AOVPatchTarget) throws -> String {
        guard let url = bundledAssetURL(target: target) else {
            throw AOVPatchError.bundledPayloadMissing(target.payloadFilename)
        }
        let enc = try Data(contentsOf: url, options: .mappedIfSafe)
        let plain = try decryptBundledAsset(enc)
        return sha256Hex(plain)
    }

    private static func reconcileBundledCacheIfNeeded(target: AOVPatchTarget) {
        guard let currentBundledSHA = try? bundledPlainSHA256(target: target) else { return }
        let defaults = UserDefaults.standard
        let recorded = defaults.string(forKey: bundledPlainSHAKey)
        if recorded != currentBundledSHA {
            if recorded != nil {
                clearOnlineCache(target: target)
                log("aov-patch: detected updated bundled IPA payload, cleared older online cache")
            }
            defaults.set(currentBundledSHA, forKey: bundledPlainSHAKey)
        }
    }

    private static func reconcileExtraBundledCacheIfNeeded() {
        let defaults = UserDefaults.standard
        for slot in extraPayloadSlots {
            guard let url = Bundle.main.url(forResource: slot.resource, withExtension: "dat"),
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  let plain = try? decryptBundledAsset(data) else {
                continue
            }
            let key = "aov_patch.online.bundled_sha256.slot\(slot.slot).v1"
            let sha = sha256Hex(plain)
            if defaults.string(forKey: key) != sha {
                if let cached = cachedOnlineSlotURL(slot.resource) {
                    try? FileManager.default.removeItem(at: cached)
                }
                defaults.set(sha, forKey: key)
            }
        }
    }

    private static func loadActiveEncryptedPayload(
        target: AOVPatchTarget
    ) throws -> (encryptedData: Data, status: AOVOnlineUpdateStatus) {
        let status = currentPayloadStatus(target: target)
        if status.source == .cachedOnline,
           let cachedURL = cachedOnlineAssetURL(target: target),
           let cachedData = try? Data(contentsOf: cachedURL, options: .mappedIfSafe),
           (try? decryptBundledAsset(cachedData)) != nil {
            return (cachedData, status)
        }
        if status.source == .cachedOnline {
            clearOnlineCache(target: target)
        }
        guard let payloadURL = bundledAssetURL(target: target) else {
            throw AOVPatchError.bundledPayloadMissing(target.payloadFilename)
        }
        do {
            let bundledData = try Data(contentsOf: payloadURL, options: .mappedIfSafe)
            return (bundledData, currentPayloadStatus(target: target))
        } catch {
            throw AOVPatchError.unexpected(error.localizedDescription)
        }
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct SourceLatest: Decodable {
        let ok: Bool?
        let version: String?
        let bundle_version: String?
        let sha256: String?
        let url: String?
        let updated_at: String?
        let files: [SourceFile]?
    }

    private struct SourceFile: Decodable {
        let slot: Int?
        let url: String?
        let sha256: String?
    }

    fileprivate static func performOnlineSync(
        target: AOVPatchTarget,
        force: Bool,
        timeout: TimeInterval
    ) async -> AOVOnlineSyncResult {
        reconcileBundledCacheIfNeeded(target: target)
        reconcileExtraBundledCacheIfNeeded()
        let current = currentPayloadStatus(target: target)
        if !force && !isOnlineUpdateEnabled {
            return .disabled(current)
        }

        let defaults = UserDefaults.standard
        let bundledSHA = (try? bundledPlainSHA256(target: target)) ?? ""

        var latest: SourceLatest?
        do {
            var metaReq = URLRequest(
                url: onlineLatestURL,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: min(timeout, 5.0)
            )
            metaReq.setValue("3105-KNS", forHTTPHeaderField: "User-Agent")
            let license = KeyAuthManager.licenseToken()
            guard !license.isEmpty else {
                return .failed("ยังไม่มีสิทธิ์จากคีย์", fallback: current)
            }
            metaReq.setValue(license, forHTTPHeaderField: "X-KNS-License")
            let (metaData, metaResp) = try await URLSession.shared.data(for: metaReq)
            if let http = metaResp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                latest = try? JSONDecoder().decode(SourceLatest.self, from: metaData)
            }
        } catch {
            return .failed(error.localizedDescription, fallback: current)
        }

        guard let latest, latest.ok == true, let version = latest.version, !version.isEmpty else {
            return .failed("Source API ไม่พร้อม", fallback: current)
        }

        let bundleVersion = latest.bundle_version ?? version
        if let recorded = defaults.string(forKey: cachedBundleKey),
           recorded == bundleVersion {
            let hasValidCache = current.source == .cachedOnline || !bundledSHA.isEmpty
            if hasValidCache {
                defaults.set(Date(), forKey: lastCheckedAtKey)
                await syncExtraPayloads(latest.files, timeout: timeout)
                return .upToDate(currentPayloadStatus(target: target))
            }
        } else if latest.bundle_version == nil,
                  let recorded = defaults.string(forKey: cachedCommitKey),
                  recorded == version {
            let hasValidCache = current.source == .cachedOnline || !bundledSHA.isEmpty
            if hasValidCache {
                defaults.set(Date(), forKey: lastCheckedAtKey)
                await syncExtraPayloads(latest.files, timeout: timeout)
                return .upToDate(currentPayloadStatus(target: target))
            }
        }

        let downloadURL = URL(string: latest.url ?? onlineRawBaseURLString) ?? URL(string: onlineRawBaseURLString)!
        var dlReq = URLRequest(
            url: downloadURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: max(timeout, 12.0)
        )
        dlReq.setValue("3105-KNS", forHTTPHeaderField: "User-Agent")
        let license = KeyAuthManager.licenseToken()
        guard !license.isEmpty else {
            return .failed("ยังไม่มีสิทธิ์จากคีย์", fallback: current)
        }
        dlReq.setValue(license, forHTTPHeaderField: "X-KNS-License")
        if !force, let etag = defaults.string(forKey: cachedETagKey) {
            dlReq.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: dlReq)
            guard let http = response as? HTTPURLResponse else {
                return .failed("Invalid HTTP response", fallback: current)
            }
            if http.statusCode == 304 {
                defaults.set(Date(), forKey: lastCheckedAtKey)
                defaults.set(bundleVersion, forKey: cachedBundleKey)
                await syncExtraPayloads(latest.files, timeout: timeout)
                return .upToDate(currentPayloadStatus(target: target))
            }
            guard (200..<300).contains(http.statusCode), !data.isEmpty else {
                return .failed("HTTP \(http.statusCode)", fallback: current)
            }

            // Validate AES-256-GCM signature before accepting downloaded bytes
            let plainRemote = try decryptBundledAsset(data)
            let remotePlainSHA = sha256Hex(plainRemote)
            let newETag = http.value(forHTTPHeaderField: "ETag")
            let existingCachedSHA = defaults.string(forKey: cachedPlainSHAKey)

            defaults.set(Date(), forKey: lastCheckedAtKey)
            defaults.set(version, forKey: cachedCommitKey)
            defaults.set(bundleVersion, forKey: cachedBundleKey)
            if let newETag {
                defaults.set(newETag, forKey: cachedETagKey)
            }

            if !bundledSHA.isEmpty && remotePlainSHA == bundledSHA {
                clearOnlineCache(target: target)
                defaults.set(version, forKey: cachedCommitKey)
                defaults.set(bundleVersion, forKey: cachedBundleKey)
                if let newETag {
                    defaults.set(newETag, forKey: cachedETagKey)
                }
                await syncExtraPayloads(latest.files, timeout: timeout)
                log("aov-patch: online payload matches bundled IPA (\(remotePlainSHA.prefix(8)))")
                return .upToDate(currentPayloadStatus(target: target))
            }

            if existingCachedSHA == remotePlainSHA,
               let cachedURL = cachedOnlineAssetURL(target: target),
               FileManager.default.fileExists(atPath: cachedURL.path) {
                await syncExtraPayloads(latest.files, timeout: timeout)
                log("aov-patch: online payload already cached (\(remotePlainSHA.prefix(8)))")
                return .upToDate(currentPayloadStatus(target: target))
            }

            guard let destURL = cachedOnlineAssetURL(target: target) else {
                return .failed("Unavailable storage path", fallback: current)
            }
            try FileManager.default.createDirectory(
                at: destURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: destURL, options: .atomic)
            defaults.set(remotePlainSHA, forKey: cachedPlainSHAKey)
            defaults.set(Date(), forKey: cachedUpdatedAtKey)
            await syncExtraPayloads(latest.files, timeout: timeout)
            log("aov-patch: downloaded & verified online payload (\(plainRemote.count) bytes, sha=\(remotePlainSHA.prefix(8)))")
            return .updated(currentPayloadStatus(target: target))
        } catch {
            log("aov-patch: online update check failed — \(error.localizedDescription)")
            return .failed(error.localizedDescription, fallback: current)
        }
    }

    private static func syncExtraPayloads(_ files: [SourceFile]?, timeout: TimeInterval) async {
        guard let files else { return }
        let license = KeyAuthManager.licenseToken()
        guard !license.isEmpty else { return }
        for slot in extraPayloadSlots {
            guard let remote = files.first(where: { $0.slot == slot.slot }),
                  let urlText = remote.url,
                  let url = URL(string: urlText) else {
                continue
            }
            do {
                var request = URLRequest(
                    url: url,
                    cachePolicy: .reloadIgnoringLocalCacheData,
                    timeoutInterval: max(timeout, 8.0)
                )
                request.setValue("3105-KNS", forHTTPHeaderField: "User-Agent")
                request.setValue(license, forHTTPHeaderField: "X-KNS-License")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
                    log("aov-patch: extra payload \(slot.filename) download failed")
                    continue
                }
                let plain = try decryptBundledAsset(data)
                let remoteSHA = sha256Hex(plain)
                if let bundledURL = Bundle.main.url(forResource: slot.resource, withExtension: "dat"),
                   let bundledData = try? Data(contentsOf: bundledURL, options: .mappedIfSafe),
                   let bundledPlain = try? decryptBundledAsset(bundledData),
                   sha256Hex(bundledPlain) == remoteSHA {
                    if let cachedURL = cachedOnlineSlotURL(slot.resource) {
                        try? FileManager.default.removeItem(at: cachedURL)
                    }
                    log("aov-patch: \(slot.filename) matches bundled IPA")
                    continue
                }
                guard let destURL = cachedOnlineSlotURL(slot.resource) else { continue }
                try FileManager.default.createDirectory(
                    at: destURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: destURL, options: .atomic)
                log("aov-patch: downloaded \(slot.filename) (\(plain.count) bytes, sha=\(remoteSHA.prefix(8)))")
            } catch {
                log("aov-patch: extra payload \(slot.filename) failed — \(error.localizedDescription)")
            }
        }
    }
}

private actor OnlineSyncCoordinator {
    static let shared = OnlineSyncCoordinator()
    private var inFlightTask: Task<AOVOnlineSyncResult, Never>?

    func run(target: AOVPatchTarget, force: Bool, timeout: TimeInterval) async -> AOVOnlineSyncResult {
        if let existing = inFlightTask {
            return await existing.value
        }
        let task = Task {
            await AOVPatchService.performOnlineSync(target: target, force: force, timeout: timeout)
        }
        inFlightTask = task
        let result = await task.value
        inFlightTask = nil
        return result
    }
}
