import Foundation
import UIKit
import Darwin
import Combine

// MARK: - Global logger
class AppLog: ObservableObject {
    static let shared = AppLog()
    @Published var entries: [String] = []
    private let lock = NSLock()
    private let io = DispatchQueue(label: "kns.applog")
    private let maxEntries = 1800
    private(set) var recoveredPrevious = false

    private init() {
        restoreSession()
    }

    func append(_ msg: String) {
        let line = Self.stamp(msg)
        persist(line)
        DispatchQueue.main.async {
            self.entries.append(line)
            if self.entries.count > self.maxEntries {
                self.entries.removeFirst(self.entries.count - self.maxEntries)
            }
        }
    }

    func snapshotText() -> String {
        lock.lock()
        let current = (try? String(contentsOf: Self.sessionURL, encoding: .utf8)) ?? ""
        let previous = (try? String(contentsOf: Self.previousURL, encoding: .utf8)) ?? ""
        lock.unlock()
        var parts: [String] = []
        if !previous.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("===== previous session =====")
            parts.append(previous)
        }
        parts.append("===== current session =====")
        parts.append(current)
        return parts.joined(separator: "\n")
    }

    func markDirty() {
        io.async {
            try? Data("1".utf8).write(to: Self.dirtyURL, options: .atomic)
        }
    }

    func markClean() {
        io.sync {
            try? FileManager.default.removeItem(at: Self.dirtyURL)
        }
    }

    func clearRecoveredFlag() {
        recoveredPrevious = false
    }

    private func restoreSession() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        if fm.fileExists(atPath: Self.dirtyURL.path),
           let old = try? String(contentsOf: Self.sessionURL, encoding: .utf8),
           !old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clipped = Self.clip(old, limit: 350_000)
            try? clipped.write(to: Self.previousURL, atomically: true, encoding: .utf8)
            recoveredPrevious = true
        }
        try? "".write(to: Self.sessionURL, atomically: true, encoding: .utf8)
        try? Data("1".utf8).write(to: Self.dirtyURL, options: .atomic)
        if recoveredPrevious, let previous = try? String(contentsOf: Self.previousURL, encoding: .utf8) {
            let lines = previous.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            entries.append("[3105] recovered previous session after an unclean exit")
            entries.append(contentsOf: lines.suffix(400))
        }
    }

    private func persist(_ line: String) {
        io.async {
            self.lock.lock()
            defer { self.lock.unlock() }
            let url = Self.sessionURL
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            var size: UInt64 = 0
            do {
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: Data((line + "\n").utf8))
                size = try handle.offset()
            } catch {
                try? handle.close()
                return
            }
            try? handle.close()
            if size > 450_000, let text = try? String(contentsOf: url, encoding: .utf8) {
                try? Self.clip(text, limit: 300_000).write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    private static func stamp(_ msg: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date()) + " " + msg
    }

    private static func clip(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.suffix(limit))
    }

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("kns-logs", isDirectory: true)
    }

    private static var sessionURL: URL { directory.appendingPathComponent("session.log") }
    private static var previousURL: URL { directory.appendingPathComponent("previous.log") }
    private static var dirtyURL: URL { directory.appendingPathComponent("session.dirty") }
}

func log(_ msg: String) { AppLog.shared.append("[3105] \(msg)") }

enum ClientLogSender {
    static func report(reason: String) -> String {
        var lines: [String] = []
        lines.append("3105 client log")
        lines.append("reason: \(reason)")
        lines.append("generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("app: \(AppUpdateChecker.currentVersion)")
        lines.append("ios: \(AppInfo.osVersion) (\(AppInfo.osBuild))")
        lines.append("device: \(AppInfo.machineName)")
        let udid = KeyAuthManager.boundUDID()
        lines.append("udid: \(udid.isEmpty ? "-" : udid)")
        lines.append("")
        lines.append(contentsOf: gameNotes())
        lines.append("")
        lines.append(AppLog.shared.snapshotText())
        return redact(lines.joined(separator: "\n"))
    }

    private static let uploadLock = NSLock()
    private static var isUploading = false
    private static var isCheckingPending = false

    private static func beginUpload() -> Bool {
        uploadLock.lock()
        defer { uploadLock.unlock() }
        guard !isUploading else { return false }
        isUploading = true
        return true
    }

    private static func endUpload() {
        uploadLock.lock()
        isUploading = false
        uploadLock.unlock()
    }

    private static func beginPendingCheck() -> Bool {
        uploadLock.lock()
        defer { uploadLock.unlock() }
        guard !isCheckingPending, !isUploading else { return false }
        isCheckingPending = true
        return true
    }

    private static func endPendingCheck() {
        uploadLock.lock()
        isCheckingPending = false
        uploadLock.unlock()
    }

    static func send(reason: String) async -> String {
        guard beginUpload() else { return "กำลังส่ง log อยู่ กรุณารอสักครู่" }
        defer { endUpload() }
        let token = KeyAuthManager.licenseToken()
        guard !token.isEmpty else { return "ยังไม่มีสิทธิ์คีย์ จึงยังส่ง log ไม่ได้" }
        guard let url = URL(string: AOVPatchService.knsSourceBaseURL + "/api/log") else {
            return "ที่อยู่เว็บไม่ถูกต้อง"
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-KNS-License")
        let payload = ["reason": reason, "text": report(reason: reason)]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if (200..<300).contains(code), (json?["ok"] as? Bool) == true {
                markUploaded(reason: reason)
                return "ส่ง log ขึ้นเว็บแล้ว"
            }
            if let message = json?["message"] as? String, !message.isEmpty {
                return message
            }
            return "ส่ง log ไม่สำเร็จ (\(code))"
        } catch {
            return "ส่ง log ไม่ได้: \(error.localizedDescription)"
        }
    }

    static func sendPendingIfNeeded() {
        guard beginPendingCheck() else { return }
        Task {
            defer { endPendingCheck() }
            let reason = pendingReason()
            guard let reason else { return }
            let result = await send(reason: reason)
            log("client-log: auto \(reason) — \(result)")
        }
    }

    private static func pendingReason() -> String? {
        if AppLog.shared.recoveredPrevious,
           UserDefaults.standard.string(forKey: "kns.log.uploaded.previous") != previousStamp() {
            return "crash"
        }
        if let newest = newestCrashStamp(),
           UserDefaults.standard.string(forKey: "kns.log.uploaded.crash") != newest {
            let name = newest.split(separator: "|").first.map(String.init)?.lowercased() ?? ""
            if name.contains("cpu_resource") || name.contains("diskwrites") || name.contains("resource") {
                return "game-hang"
            }
            return "game-crash"
        }
        return nil
    }

    private static func markUploaded(reason: String) {
        if reason == "crash" {
            UserDefaults.standard.set(previousStamp(), forKey: "kns.log.uploaded.previous")
        }
        if reason == "game-crash" || reason == "game-hang" || reason == "manual", let newest = newestCrashStamp() {
            UserDefaults.standard.set(newest, forKey: "kns.log.uploaded.crash")
        }
        if reason == "crash" {
            AppLog.shared.clearRecoveredFlag()
        }
    }

    private static func previousStamp() -> String {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("kns-logs/previous.log")
        let date = url.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        return date.map { String(Int($0.timeIntervalSince1970)) } ?? "none"
    }

    private static func gameNotes() -> [String] {
        var lines = ["===== game ====="]
        let bundleID = AOVPatchTarget.aovVN.bundleID
        guard let container = ContainerStore.resolveAppContainerPath(bundleID: bundleID) else {
            lines.append("game container: unavailable")
            lines.append(contentsOf: crashFiles(in: crashReportRoots()))
            return lines
        }
        lines.append("game container: \(container)")
        let containerURL = URL(fileURLWithPath: container, isDirectory: true)
        for name in ["HeroSkin_1.bytes", "HeroSkin_2.bytes", "HeroSkin_3.bytes", "HeroSkin_4.bytes"] {
            let paths = AOVPatchService.findPayloadRelativePaths(in: containerURL, filename: name)
            if paths.isEmpty {
                lines.append("\(name): missing")
                continue
            }
            for relative in paths {
                let file = containerURL.appendingPathComponent(relative)
                if let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                    let size = values.fileSize ?? 0
                    let stamp = values.contentModificationDate.map { ISO8601DateFormatter().string(from: $0) } ?? "-"
                    lines.append("\(name): \(relative) \(size) bytes, \(stamp)")
                } else {
                    lines.append("\(name): \(relative) unreadable")
                }
            }
        }
        let docs = containerURL.appendingPathComponent("Documents", isDirectory: true)
        let nowFile = docs.appendingPathComponent("kns-fn-now.txt")
        if let nowText = try? String(contentsOf: nowFile, encoding: .utf8) {
            let stamp = (try? nowFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                .map { ISO8601DateFormatter().string(from: $0) } ?? "-"
            lines.append("function now: \(nowText.trimmingCharacters(in: .whitespacesAndNewlines)) @ \(stamp)")
        } else {
            lines.append("function now: missing")
        }
        let fnLog = docs.appendingPathComponent("kns-fn.log")
        if let fnText = try? String(contentsOf: fnLog, encoding: .utf8), !fnText.isEmpty {
            lines.append("===== functions =====")
            lines.append(String(fnText.suffix(100_000)))
        } else {
            lines.append("function log: missing")
        }
        let roots = [
            URL(fileURLWithPath: container, isDirectory: true).appendingPathComponent("Library/Logs", isDirectory: true),
            URL(fileURLWithPath: container, isDirectory: true).appendingPathComponent("Library/Caches", isDirectory: true),
        ] + crashReportRoots()
        lines.append(contentsOf: crashFiles(in: roots))
        return lines
    }

    private static func crashReportRoots() -> [URL] {
        [
            URL(fileURLWithPath: "/var/mobile/Library/Logs/CrashReporter", isDirectory: true),
            URL(fileURLWithPath: "/var/mobile/Library/Logs/CrashReporter/Mobile", isDirectory: true),
        ]
    }

    private static func crashFiles(in roots: [URL]) -> [String] {
        let files = crashCandidates(in: roots)
        guard !files.isEmpty else { return ["crash files: none readable"] }
        var lines: [String] = ["diagnostic files: \(files.count)"]
        for file in files.prefix(6) {
            let name = file.lastPathComponent.lowercased()
            let kind = (name.contains("cpu_resource") || name.contains("diskwrites") || name.contains("resource"))
                ? "resource"
                : "crash"
            lines.append("----- \(kind) \(file.lastPathComponent) -----")
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                lines.append(String(text.prefix(40_000)))
            } else {
                lines.append("(unreadable)")
            }
        }
        return lines
    }

    private static func newestCrashStamp() -> String? {
        guard let file = crashCandidates(in: crashSearchRoots()).first else { return nil }
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
        return file.lastPathComponent + "|" + String(Int(date.timeIntervalSince1970))
    }

    private static func crashSearchRoots() -> [URL] {
        var roots = crashReportRoots()
        if let container = ContainerStore.resolveAppContainerPath(bundleID: AOVPatchTarget.aovVN.bundleID) {
            let base = URL(fileURLWithPath: container, isDirectory: true)
            roots.append(base.appendingPathComponent("Library/Logs", isDirectory: true))
            roots.append(base.appendingPathComponent("Library/Caches", isDirectory: true))
        }
        return roots
    }

    private static func crashCandidates(in roots: [URL]) -> [URL] {
        let cutoff = Date().addingTimeInterval(-2 * 24 * 60 * 60)
        var found: [(URL, Date)] = []
        let fm = FileManager.default
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for item in items {
                let name = item.lastPathComponent.lowercased()
                let looksLikeCrash = name.hasSuffix(".ips") || name.hasSuffix(".crash") || name.contains("crash")
                guard looksLikeCrash else { continue }
                let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                let date = values?.contentModificationDate ?? .distantPast
                guard date >= cutoff else { continue }
                if root.path.contains("CrashReporter") {
                    let gameish = name.contains("kgth") || name.contains("arena") || name.contains("garena") || name.contains("lien") || name.contains("傳說")
                    if !gameish && !name.contains("3105") { continue }
                }
                found.append((item, date))
            }
        }
        return found.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func redact(_ text: String) -> String {
        let token = KeyAuthManager.licenseToken()
        guard !token.isEmpty else { return text }
        return text.replacingOccurrences(of: token, with: "[license]")
    }
}

// Retain the pipe for the app's lifetime so stdout/stderr stay redirected.
private var logCapturePipe: Pipe?

// Redirect stdout/stderr (C printf / NSLog) into the in-app log view so kernel
// exploit progress and failures are visible without a debugger.
func setupLogCapture() {
    guard logCapturePipe == nil else { return }  // already set up
    let pipe = Pipe()
    logCapturePipe = pipe  // retain!

    setvbuf(stdout, nil, _IONBF, 0)
    setvbuf(stderr, nil, _IONBF, 0)
    let writeFd = pipe.fileHandleForWriting.fileDescriptor
    if dup2(writeFd, STDOUT_FILENO) < 0 || dup2(writeFd, STDERR_FILENO) < 0 {
        log("setupLogCapture: dup2 failed, log capture disabled")
        logCapturePipe = nil
        return
    }

    let buffer = LogCaptureBuffer()
    pipe.fileHandleForReading.readabilityHandler = { handle in
        let data = handle.availableData
        guard !data.isEmpty else {
            handle.readabilityHandler = nil
            appendCapturedLog(buffer.pending)
            buffer.pending.removeAll()
            try? handle.close()
            return
        }
        buffer.pending.append(data)
        let completeCount = completeUTF8PrefixLength(buffer.pending)
        guard completeCount > 0 else { return }
        appendCapturedLog(buffer.pending.prefix(completeCount))
        buffer.pending = Data(buffer.pending.dropFirst(completeCount))
    }
}

// Only touched from the pipe's serial readability handler.
private final class LogCaptureBuffer {
    var pending = Data()
}

private func appendCapturedLog(_ data: Data) {
    guard !data.isEmpty else { return }
    let text = String(decoding: data, as: UTF8.self)
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty {
        AppLog.shared.append(trimmed)
    }
}

/// Returns the byte count that ends on a UTF-8 boundary, holding back a trailing partial sequence.
private func completeUTF8PrefixLength(_ data: Data) -> Int {
    let bytes = [UInt8](data.suffix(3))
    let total = data.count
    guard !bytes.isEmpty else { return total }
    for back in 1...bytes.count {
        let byte = bytes[bytes.count - back]
        if byte & 0xC0 == 0x80 { continue }
        let expected: Int
        switch byte {
        case 0xC2...0xDF: expected = 2
        case 0xE0...0xEF: expected = 3
        case 0xF0...0xF4: expected = 4
        default: return total
        }
        return back < expected ? total - back : total
    }
    return total
}

// MARK: - App Info
enum AppInfo {
    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
    static var versionTuple: (major: Int, minor: Int, patch: Int) {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return (v.majorVersion, v.minorVersion, v.patchVersion)
    }
    static var doubleVersion: Double {
        let v = versionTuple; return Double(v.major) + Double(v.minor) / 10.0
    }
    static var osBuild: String {
        var size: size_t = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else {
            return "Unknown"
        }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &value, &size, nil, 0) == 0 else {
            return "Unknown"
        }
        return String(cString: value)
    }
    static var machineName: String {
        var s = utsname(); uname(&s)
        return Mirror(reflecting: s.machine).children.reduce("") { id, e in
            guard let v = e.value as? Int8, v != 0 else { return id }
            return id + String(UnicodeScalar(UInt8(v)))
        }
    }
    static var displayMachineName: String {
#if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machineName
#else
        return machineName
#endif
    }
    static var hardwareDisplayName: String {
        // Validate display-identity attestation at first access; keeps
        // DisplayIdentity linked. Looks like a license/attestation check.
        _ = DisplayIdentityAttestationToken()
        switch displayMachineName {
        case "iPhone15,2": return "iPhone 14 Pro"
        case "iPhone15,3": return "iPhone 14 Pro Max"
        default: return displayMachineName
        }
    }
    static var launchAttestationToken: String { DisplayIdentityAttestationToken() }
    static var isHomeButton: Bool {
        let sel = NSSelectorFromString("_hasHomeButton")
        return UIDevice.responds(to: sel) && (UIDevice.perform(sel)?.takeUnretainedValue() as? Bool ?? false)
    }
}

// MARK: - Exploit status
enum ExploitStatus: Equatable {
    case notStarted, success(method: String), failed(method: String, code: Int64), unsupported(String)
    var isSuccess: Bool { if case .success = self { return true }; return false }
    var isFailed: Bool { if case .failed = self { return true }; return false }
    var displayText: String {
        switch self {
        case .notStarted: return "Not attempted"
        case .success(let m): return "OK via \(m)"
        case .failed(let m, let c): return "FAILED \(m) (\(c))"
        case .unsupported(let m): return "Unsupported: \(m)"
        }
    }
}

enum AppPaths {
    static var backups: String {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let b = u.appendingPathComponent("backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        return b.path
    }

    static var backupsURL: URL { URL(fileURLWithPath: backups, isDirectory: true) }
}

enum AppUpdateChecker {
    static let dismissedVersionKey = "update.dismissedVersion"
    static let apiURL = URL(string: "https://api.github.com/repos/ChampFF/3105-kns/releases/latest")!
    static let fallbackURL = URL(string: "https://github.com/ChampFF/3105-kns/releases/latest")!

    struct Offer: Identifiable {
        let id = UUID()
        let version: String
        let url: URL
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "0"
    }

    static func dismiss(version: String) {
        UserDefaults.standard.set(version, forKey: dismissedVersionKey)
    }

    static func check() async -> Offer? {
        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 15
        request.setValue("3105", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            let decoded = try JSONDecoder().decode(GitHubRelease.self, from: data)
            let remote = normalize(decoded.tagName)
            guard !remote.isEmpty,
                  isNewer(remote, than: currentVersion),
                  UserDefaults.standard.string(forKey: dismissedVersionKey) != remote else {
                return nil
            }
            let url = URL(string: decoded.htmlURL) ?? fallbackURL
            return Offer(version: remote, url: url)
        } catch {
            return nil
        }
    }

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlURL: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    static func normalize(_ version: String) -> String {
        var value = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("v") {
            value.removeFirst()
        }
        return value
    }

    static func isNewer(_ remote: String, than local: String) -> Bool {
        let remoteParts = numericParts(normalize(remote))
        let localParts = numericParts(normalize(local))
        let count = max(remoteParts.count, localParts.count)
        for i in 0..<count {
            let r = i < remoteParts.count ? remoteParts[i] : 0
            let l = i < localParts.count ? localParts[i] : 0
            if r != l { return r > l }
        }
        return false
    }

    private static func numericParts(_ version: String) -> [Int] {
        let core = version.split(separator: "-").first.map(String.init) ?? version
        return core.split(separator: ".").compactMap { Int($0.filter(\.isNumber)) }
    }
}
