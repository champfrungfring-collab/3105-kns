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
    /// True while launch defer timer is counting down before auto kexploit (badge ≠「พร้อม」).
    @Published private(set) var kernelExploitDeferredPending = false

    private var kernelExploitLaunchScheduled = false
    private var kernelExploitDeferredWork: DispatchWorkItem?
    private(set) var kernelExploitSessionActive = false

    /// Skip KeyAuth / detectSupport while kexploit is scheduled or running (reduces races).
    var shouldDeferSystemMaintenance: Bool {
        kernelExploitDeferredPending || kernelExploitRunning || kernelExploitSessionActive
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

        if !supported && ExploitSupportPolicy.recognizesVersion(
            major: v.major, minor: v.minor, patch: v.patch
        ) {
            log("compatibility: detected iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)); version detection is recognized, but device runtime and exploit compatibility are not verified")
        }

        unsupportedMessage = supported ? nil : "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))"
        if let unsupportedMessage {
            exploitStatus = .unsupported(unsupportedMessage)
            return
        }

        let applicable = KernelExploit.isApplicable(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
        guard applicable else { return }

        refreshKernelExploitStatus()
        scheduleDeferredKernelExploitAtLaunchIfNeeded()
    }

    private func scheduleDeferredKernelExploitAtLaunchIfNeeded() {
        guard kernelExploitApplicable,
              !kernelExploitLaunchScheduled,
              !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        kernelExploitLaunchScheduled = true
        kernelExploitDeferredPending = true
        let uptime = ProcessInfo.processInfo.systemUptime
        let delay = max(10.0, min(30.0, 120.0 - uptime))
        log("app: kernel exploit scheduled in \(String(format: "%.0f", delay))s (launch, all iOS)")
        kernelExploitDeferredWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.kernelExploitDeferredPending = false
            self.runKernelExploitIfNeeded(preSettleSeconds: 2.5)
        }
        kernelExploitDeferredWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelDeferredKernelExploitTimer() {
        kernelExploitDeferredWork?.cancel()
        kernelExploitDeferredPending = false
    }

    private var kernelExploitWaitMaxTicks: Int {
        let major = AppInfo.versionTuple.major
        if ExploitRouter.usesTerminus(major: major, isA18Above: false) {
            return 1200
        }
        return 180
    }

    /// Wait while a kexploit started elsewhere is still running (45s DarkSword / up to 5 min Terminus).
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
        if kernelExploitApplicable && exploitStatus.isFailed {
            return "เปิดสิทธิ์บนเครื่องนี้ไม่สำเร็จ ให้ปิดแอปจากหน้าต่างล่าสุดแล้วลองเปิดใหม่"
        }
        return nil
    }

    /// Zip-style patch: wait for launch defer / in-flight kexploit, never run apply before rights are ready.
    @MainActor
    func awaitKernelExploitReadinessForPatch() async -> String? {
        refreshKernelExploitStatus()
        guard kernelExploitApplicable else { return nil }
        if exploitStatus.isFailed {
            return "เปิดสิทธิ์บนเครื่องนี้ไม่สำเร็จ ให้ปิดแอปจากหน้าต่างล่าสุดแล้วลองเปิดใหม่"
        }
        guard !exploitStatus.isSuccess else { return nil }

        if kernelExploitRunning {
            return await waitForKernelExploitFinishIfRunning()
        }

        if kernelExploitDeferredPending {
            var ticks = 0
            let maxWait = 120
            while kernelExploitDeferredPending && !kernelExploitRunning && ticks < maxWait {
                try? await Task.sleep(nanoseconds: 250_000_000)
                ticks += 1
            }
        }

        refreshKernelExploitStatus()
        if exploitStatus.isSuccess { return nil }
        if kernelExploitRunning {
            return await waitForKernelExploitFinishIfRunning()
        }
        guard !exploitStatus.isFailed else {
            return "เปิดสิทธิ์บนเครื่องนี้ไม่สำเร็จ ให้ปิดแอปจากหน้าต่างล่าสุดแล้วลองเปิดใหม่"
        }

        cancelDeferredKernelExploitTimer()
        let uptime = ProcessInfo.processInfo.systemUptime
        let settle = max(5.0, min(15.0, 120.0 - uptime))
        log("app: patch requested rights early — settle \(String(format: "%.1f", settle))s then kexploit")
        runKernelExploitIfNeeded(preSettleSeconds: settle)
        return await waitForKernelExploitFinishIfRunning()
    }

    func refreshKernelExploitStatus() {
        guard !kernelExploitRunning else { return }

        if KernelExploit.requiresSandboxEscape {
            if KernelExploit.hasSandboxAccess() {
                if !exploitStatus.isSuccess {
                    exploitStatus = .success(method: "kexploit")
                    log("app: existing sandbox access is still active; skipping kernel exploit")
                }
            } else if exploitStatus.isSuccess {
                exploitStatus = .notStarted
                log("app: sandbox access is no longer active")
            }
        }
    }

    func runKernelExploitIfNeeded(preSettleSeconds: TimeInterval = 0) {
        refreshKernelExploitStatus()
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        cancelDeferredKernelExploitTimer()
        kernelExploitRunning = true
        kernelExploitSessionActive = true
        exploitStatus = .notStarted
        log("app: running kernel exploit on background...")
        UIApplication.shared.isIdleTimerDisabled = true
        DispatchQueue.global(qos: .utility).async {
            if preSettleSeconds > 0 {
                Thread.sleep(forTimeInterval: preSettleSeconds)
            }
            let ok = KernelExploit.run()
            DispatchQueue.main.async {
                self.kernelExploitRunning = false
                self.kernelExploitSessionActive = false
                UIApplication.shared.isIdleTimerDisabled = false
                if ok {
                    self.exploitStatus = .success(method: "kexploit")
                    if KernelExploit.requiresSandboxEscape {
                        log("app: kernel exploit success — sandbox access verified")
                    } else {
                        log("app: kernel exploit success — kernel access active")
                    }
                } else {
                    self.exploitStatus = .failed(method: "kexploit", code: -1)
                    log("app: kernel exploit failed — relaunch the app before retrying")
                }
            }
        }
    }
}
