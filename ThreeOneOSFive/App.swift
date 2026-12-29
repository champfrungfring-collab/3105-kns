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
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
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

    private var autoRunAttempted = false
    private var autoRunArmed = false
    private var deferredAutoRunWork: DispatchWorkItem?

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

        let applicable = KernelExploit.isApplicable(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
        guard applicable else { return }

        refreshKernelExploitStatus()
        armAutoKernelExploitWhenReady()
    }

    /// Auto kexploit once per launch — never immediately when scan ends (that matched your bounce before “พร้อม”).
    private func armAutoKernelExploitWhenReady() {
        guard kernelExploitApplicable,
              !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed,
              !autoRunAttempted,
              !autoRunArmed else { return }
        autoRunArmed = true

        refreshKernelExploitStatus()
        if exploitStatus.isSuccess {
            log("app: sandbox already active — skip scheduled kexploit")
            return
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        let bootRemain = max(0, 90 - uptime)
        let postSettle: TimeInterval = 25
        let delay = bootRemain + postSettle
        log("app: kernel exploit scheduled in \(Int(delay))s (boot settle + quiet period, all iOS)")

        deferredAutoRunWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.maybeAutoRunKernelExploit(reason: "deferred after launch")
        }
        deferredAutoRunWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// After scan: only re-check cached access — do not start kexploit here.
    func notifyInitialContainerScanFinished() {
        refreshKernelExploitStatus()
        if exploitStatus.isSuccess {
            deferredAutoRunWork?.cancel()
            deferredAutoRunWork = nil
            log("app: access OK after scan — cancelled scheduled kexploit")
        }
    }

    private func maybeAutoRunKernelExploit(reason: String = "automatic") {
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed,
              !autoRunAttempted else { return }
        autoRunAttempted = true
        log("app: starting kernel exploit (\(reason))")
        runKernelExploitIfNeeded()
    }

    private func refreshKernelExploitStatus() {
        guard !kernelExploitRunning else { return }

        if KernelExploit.hasSandboxAccess() {
            if !exploitStatus.isSuccess {
                exploitStatus = .success(method: "kexploit")
                log("app: sandbox access active (cached tokens or prior escape)")
            }
            return
        }

        if KernelExploit.requiresSandboxEscape, exploitStatus.isSuccess {
            exploitStatus = .notStarted
            log("app: sandbox access is no longer active")
        }
    }

    private var exploitBackgroundTask: UIBackgroundTaskIdentifier = .invalid

    func runKernelExploitIfNeeded() {
        refreshKernelExploitStatus()
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        kernelExploitRunning = true
        exploitStatus = .notStarted
        UIApplication.shared.isIdleTimerDisabled = true
        if exploitBackgroundTask == .invalid {
            exploitBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "kernel exploit") { }
        }
        log("app: running kernel exploit on background...")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = KernelExploit.run()
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = false
                if self.exploitBackgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.exploitBackgroundTask)
                    self.exploitBackgroundTask = .invalid
                }
                self.kernelExploitRunning = false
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
