import SwiftUI
import UIKit

@main
struct ThreeOneOSFiveApp: App {
    @StateObject private var keyAuth = KeyAuthManager()
    @StateObject private var appState = AppState()
    @StateObject private var patchDraftCoordinator = PatchDraftCoordinator()
    @StateObject private var fileOperationCoordinator = FileOperationCoordinator()
    @StateObject private var patchStore = PatchProjectStore()
    @StateObject private var repositoryStore = PackageRepositoryStore()
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.vietnamese.rawValue
    @State private var showOnboarding = OnboardingStore.shouldShow()
    @State private var showAttribution = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        AppLanguage.applyThaiDefaultIfNeeded()
        AppLogNative.register()
        setupLogCapture()
        AppTheme.configureGlobalAppearance()
        log("app: 3105 launching — iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) \(AppInfo.machineName)")
        SandboxAccess.prepare()
    }

    private var language: AppLanguage {
        AppLanguage(rawValue: languageCode) ?? .vietnamese
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if keyAuth.isAuthorized {
                    ContentView()
                        .environmentObject(keyAuth)
                        .environmentObject(appState)
                        .environmentObject(patchDraftCoordinator)
                        .environmentObject(fileOperationCoordinator)
                        .environmentObject(patchStore)
                        .environmentObject(repositoryStore)
                        .environment(\.appLanguage, language)
                        .environment(\.locale, language.locale)
                        .environment(\.onboardingIsPresented, showOnboarding)
                        .opacity(showOnboarding ? 0 : 1)
                        .allowsHitTesting(!showOnboarding)

                    if showOnboarding {
                        OnboardingView {
                            OnboardingStore.markCompleted()
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                showOnboarding = false
                            }
                            DispatchQueue.main.async {
                                appState.detectSupport()
                            }
                        }
                        .environment(\.appLanguage, language)
                        .environment(\.locale, language.locale)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.98))
                        )
                        .zIndex(1)
                    }
                } else {
                    KeyAuthGateView(keyAuth: keyAuth)
                        .zIndex(10)
                }
            }
            .displayIdentityAttribution(isPresented: $showAttribution, enabled: keyAuth.isAuthorized && !showOnboarding)
            .preferredColorScheme(.dark)
            .tint(AppTheme.accent)
            .sheet(isPresented: $showAttribution) {
                DisplayAttributionSheet()
            }
            .onAppear {
                if keyAuth.isAuthorized && !showOnboarding {
                    appState.detectSupport()
                }
            }
            .onChange(of: keyAuth.isAuthorized) { authorized in
                if authorized && !showOnboarding {
                    appState.detectSupport()
                }
                if authorized {
                    ClientLogSender.sendPendingIfNeeded()
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .background {
                    AppLog.shared.markClean()
                    return
                }
                guard phase == .active else { return }
                AppLog.shared.markDirty()
                if !keyAuth.isAuthorized {
                    keyAuth.refreshUDIDIfNeeded()
                    return
                }
                guard !appState.shouldDeferSystemMaintenance else { return }
                if !showOnboarding {
                    keyAuth.revalidateLicense()
                }
                ClientLogSender.sendPendingIfNeeded()
                guard !showOnboarding else { return }
                appState.detectSupport()
            }
            .onOpenURL { url in
                if url.host == "udid" || url.absoluteString.contains("udid") {
                    keyAuth.refreshUDIDIfNeeded()
                    return
                }
                guard keyAuth.isAuthorized else { return }
                patchDraftCoordinator.presentImport(url)
            }
        }
    }
}

class AppState: ObservableObject {
    @Published var exploitStatus: ExploitStatus = .notStarted
    @Published var unsupportedMessage: String?
    @Published var kernelExploitRunning = false

    private static let kexploitQueue = DispatchQueue(label: "kns.kernel.exploit", qos: .utility)
    private(set) var kernelExploitSessionActive = false
    private var autoRunAttempted = false

    var shouldDeferSystemMaintenance: Bool {
        kernelExploitRunning || kernelExploitSessionActive
    }

    var kernelExploitApplicable: Bool {
        KernelExploit.isApplicable(
            major: AppInfo.versionTuple.major,
            minor: AppInfo.versionTuple.minor,
            patch: AppInfo.versionTuple.patch,
            build: AppInfo.osBuild
        )
    }

    var isSupported: Bool { unsupportedMessage == nil }

    func detectSupport() {
        let v = AppInfo.versionTuple
        let supported = ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--simulate-access") {
            exploitStatus = .success(method: "Simulator preview")
        }
#endif

        unsupportedMessage = supported ? nil : "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))"
        if let unsupportedMessage {
            exploitStatus = .unsupported(unsupportedMessage)
            return
        }

        log("app: sandbox backend \(SandboxAccess.backend.displayName)")

        if KernelExploit.isLegacyContainerMode {
            if !exploitStatus.isSuccess {
                exploitStatus = .success(method: "MHA container mode")
                log("app: iOS \(AppInfo.osVersion) running in MHA/TrollStore container mode (kernel exploit skipped)")
            }
            return
        }

        if SandboxAccess.needsAirLift || AirLiftService.usesAirLiftHomeMode {
            exploitStatus = .notStarted
            log("app: AirLift pairing mode — open Settings → AirLift before patching")
            return
        }

        let backend = SandboxAccess.backend
        if backend == .badQuery || backend == .worseQuery {
            runQueryAccessSetup(backend: backend, forceFresh: false)
            return
        }

        guard kernelExploitApplicable else { return }

        refreshKernelExploitStatus()
        maybeAutoRunKernelExploit()
    }

    private func maybeAutoRunKernelExploit() {
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed,
              !autoRunAttempted else { return }
        autoRunAttempted = true
        log("app: starting kernel exploit automatically")
        runKernelExploitIfNeeded()
    }

    private var kernelExploitWaitMaxTicks: Int { 240 }

    @MainActor
    func waitForKernelExploitFinishIfRunning() async -> String? {
        guard kernelExploitRunning else { return nil }
        var ticks = 0
        while kernelExploitRunning && ticks < kernelExploitWaitMaxTicks {
            try? await Task.sleep(nanoseconds: 250_000_000)
            ticks += 1
        }
        if kernelExploitRunning {
            return "เริ่มระบบนานเกินไป ให้ปิดแอปจากหน้าต่างล่าสุดแล้วเปิดใหม่"
        }
        if needsAccessForPatch && exploitStatus.isFailed {
            return "เปิดสิทธิ์บนเครื่องนี้ไม่สำเร็จ ให้ปิดแอปจากหน้าต่างล่าสุดแล้วลองเปิดใหม่"
        }
        return nil
    }

    private var needsAccessForPatch: Bool {
        switch SandboxAccess.backend {
        case .legacyContainer:
            return false
        case .airLift:
            return false
        case .unsupported:
            return false
        default:
            return kernelExploitApplicable || SandboxAccess.backend == .badQuery || SandboxAccess.backend == .worseQuery
        }
    }

    @MainActor
    func prepareKernelExploitForPatchIfNeeded() async -> String? {
        if SandboxAccess.needsAirLift || AirLiftService.usesAirLiftHomeMode {
            if !AirLiftService.shared.isConnected {
                return "ต้องตั้งค่า AirLift (Settings → AirLift) ให้ pairing พร้อมก่อนแพตช์"
            }
            return nil
        }
        if KernelExploit.isLegacyContainerMode {
            return nil
        }

        refreshKernelExploitStatus()
        guard needsAccessForPatch else { return nil }
        if exploitStatus.isFailed {
            return "เปิดสิทธิ์บนเครื่องนี้ไม่สำเร็จ ให้ปิดแอปจากหน้าต่างล่าสุดแล้วลองเปิดใหม่"
        }
        guard !exploitStatus.isSuccess else { return nil }

        if let waitError = await waitForKernelExploitFinishIfRunning() {
            return waitError
        }

        let backend = SandboxAccess.backend
        if backend == .badQuery || backend == .worseQuery {
            log("app: quiesce 4s after patch/Container I/O before \(backend.displayName) probe")
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            runQueryAccessSetup(backend: backend, forceFresh: true)
            return await waitForKernelExploitFinishIfRunning()
        }

        refreshKernelExploitStatus()
        guard !exploitStatus.isSuccess, !kernelExploitRunning else { return nil }

        log("app: quiesce 4s after patch/Container I/O before kernel exploit")
        try? await Task.sleep(nanoseconds: 4_000_000_000)

        refreshKernelExploitStatus()
        guard !exploitStatus.isSuccess, !kernelExploitRunning else { return nil }

        log("app: starting kernel exploit (patch flow only)")
        runKernelExploitIfNeeded()
        return await waitForKernelExploitFinishIfRunning()
    }

    private func refreshKernelExploitStatus() {
        guard !kernelExploitRunning else { return }

        if KernelExploit.requiresSandboxEscape {
            if KernelExploit.hasSandboxAccess() {
                if !exploitStatus.isSuccess {
                    exploitStatus = .success(method: SandboxAccess.backend.displayName)
                    log("app: existing \(SandboxAccess.backend.displayName) access is still active")
                }
            } else if exploitStatus.isSuccess {
                exploitStatus = .notStarted
                log("app: sandbox access is no longer active")
            }
        }
    }

    func runKernelExploitIfNeeded() {
        guard !SandboxAccess.needsAirLift, !AirLiftService.usesAirLiftHomeMode else { return }
        let selectedBackend = SandboxAccess.backend
        if selectedBackend == .badQuery || selectedBackend == .worseQuery {
            runQueryAccessSetup(backend: selectedBackend, forceFresh: true)
            return
        }
        refreshKernelExploitStatus()
        guard !kernelExploitRunning,
              !kernelExploitSessionActive,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        kernelExploitRunning = true
        kernelExploitSessionActive = true
        exploitStatus = .notStarted
        let backend = SandboxAccess.backend
        log("app: running \(backend.displayName) access setup on dedicated queue...")
        UIApplication.shared.isIdleTimerDisabled = true
        Self.kexploitQueue.async {
            let ok = KernelExploit.run()
            DispatchQueue.main.async {
                self.kernelExploitRunning = false
                self.kernelExploitSessionActive = false
                UIApplication.shared.isIdleTimerDisabled = false
                if ok {
                    self.exploitStatus = .success(method: backend.displayName)
                    log("app: \(backend.displayName) access active")
                } else {
                    self.exploitStatus = .failed(method: backend.displayName, code: -1)
                    if backend == .worseQuery && !SandboxAccess.hasAppGroup {
                        log("app: worse_query needs an App Group; re-sign with AltStore/SideStore/Sideloadly")
                    } else {
                        log("app: \(backend.displayName) setup failed — relaunch the app before retrying")
                    }
                }
            }
        }
    }

    private func runQueryAccessSetup(backend: SandboxBackend, forceFresh: Bool) {
        guard !kernelExploitRunning, isSupported,
              SandboxAccess.backend == backend else { return }
        kernelExploitRunning = true
        kernelExploitSessionActive = true
        if forceFresh || SandboxAccess.lastProbeResult == nil {
            exploitStatus = .notStarted
        }
        log("app: verifying \(backend.displayName) access fresh=\(forceFresh)")
        Self.kexploitQueue.async {
            let ok = forceFresh ? KernelExploit.run() : SandboxAccess.probeCached()
            DispatchQueue.main.async {
                self.kernelExploitRunning = false
                self.kernelExploitSessionActive = false
                guard self.isSupported, SandboxAccess.backend == backend else { return }
                if ok && SandboxAccess.lastProbeResult != true {
                    self.exploitStatus = .notStarted
                    return
                }
                if ok {
                    self.exploitStatus = .success(method: backend.displayName)
                    log("app: \(backend.displayName) access verified")
                } else {
                    self.exploitStatus = .failed(method: backend.displayName, code: -1)
                    log("app: \(backend.displayName) access verification failed; manual retry is available")
                }
            }
        }
    }
}
