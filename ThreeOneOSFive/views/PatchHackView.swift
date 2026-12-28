import SwiftUI
import UIKit

private enum PatchHackPalette {
    static let background = Color(red: 0.027, green: 0.043, blue: 0.035)          // #070B09
    static let card = Color(red: 0.055, green: 0.086, blue: 0.071)                // #0E1612
    static let cardInner = Color(red: 0.043, green: 0.071, blue: 0.059)           // #0B120F
    static let cardBorder = Color(red: 0.114, green: 0.176, blue: 0.145)          // #1D2D25
    static let chipBg = Color(red: 0.075, green: 0.114, blue: 0.094)              // #131D18
    static let chipBorder = Color(red: 0.145, green: 0.235, blue: 0.192)          // #253C31
    static let neon = Color(red: 0.067, green: 0.910, blue: 0.486)                // #11E87C
    static let neonBright = Color(red: 0.118, green: 0.949, blue: 0.514)          // #1EF283
    static let neonDim = Color(red: 0.063, green: 0.165, blue: 0.114)             // #102A1D
    static let neonBorder = Color(red: 0.110, green: 0.341, blue: 0.227)          // #1C573A
    static let restoreBg = Color(red: 0.149, green: 0.071, blue: 0.078)           // #261214
    static let restoreText = Color(red: 0.973, green: 0.388, blue: 0.400)         // #F86366
    static let restoreBorder = Color(red: 0.451, green: 0.161, blue: 0.176)       // #73292D
    static let textPrimary = Color(red: 0.949, green: 0.969, blue: 0.957)         // #F2F7F4
    static let textMuted = Color(red: 0.545, green: 0.635, blue: 0.588)           // #8BA296
    static let warnAmber = Color(red: 0.984, green: 0.749, blue: 0.141)           // #FBBF24
}

struct PatchHackView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var keyAuth: KeyAuthManager
    @EnvironmentObject private var appState: AppState
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.vietnamese.rawValue
    @AppStorage(AOVPatchService.onlineUpdateEnabledKey) private var onlineUpdateEnabled = false

    @State private var selectedTargetIDs: Set<String> = [AOVPatchTarget.aovVN.id]
    @State private var inspection = AOVTargetInspection(
        isInstalled: false,
        isApplied: false,
        matchedPaths: []
    )
    @State private var isScanning = false
    @State private var isWorking = false
    @State private var isCheckingOnline = false
    @State private var onlineStatus = AOVPatchService.currentPayloadStatus()
    @State private var onlineNote: String?
    @State private var didInitialOnlineCheck = false
    @State private var showOnlinePasswordModal = false
    @State private var onlinePasswordInput = ""
    @State private var onlinePasswordError: String?
    @State private var isVerifyingOnlinePassword = false
    @State private var overlay: PatchHackOverlay?

    let onOpenFiles: () -> Void
    let onOpenFullHub: () -> Void
    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private let targets = AOVPatchTarget.allTargets

    private var selectedCount: Int {
        selectedTargetIDs.count
    }

    private var areAllSelected: Bool {
        selectedCount == targets.count && !targets.isEmpty
    }

    /// Kernel / Terminus must finish before patch writes game data (patch must not start exploit).
    private var needsSystemAccessBeforePatch: Bool {
        appState.kernelExploitApplicable
            && !appState.exploitStatus.isSuccess
            && !appState.exploitStatus.isFailed
    }

    private var patchAllowed: Bool {
        selectedCount > 0 && !needsSystemAccessBeforePatch && !isWorking
    }

    private var deviceIdentifierLabel: String {
        if !keyAuth.deviceUDID.isEmpty {
            return keyAuth.deviceUDID
        }
        return UIDevice.current.identifierForVendor?.uuidString.lowercased()
            ?? AOVPatchTarget.aovVN.bundleID
    }

    private var heroBrandImage: UIImage? {
        if let path = Bundle.main.path(forResource: "menu_icon", ofType: "jpg"),
           let image = UIImage(contentsOfFile: path) {
            return image
        }
        return UIImage(named: "menu_icon")
    }

    private var statusBadgeText: String {
        if isWorking {
            return language.text("patch_hack.status_working")
        }
        if appState.kernelExploitRunning {
            if AppInfo.versionTuple.major >= 27 {
                return "กำลังเริ่ม Terminus (1–5 นาที)…"
            }
            return "กำลังเริ่มระบบ..."
        }
        if isScanning {
            return language.text("patch_hack.status_scanning")
        }
        if !appState.isSupported {
            return language.text("settings.unsupported")
        }
        if appState.kernelExploitApplicable && appState.exploitStatus.isFailed {
            return "เริ่มระบบไม่สำเร็จ"
        }
        if needsSystemAccessBeforePatch {
            return language.text("patch_hack.status_need_system")
        }
        if inspection.isApplied {
            return language.text("patch_hack.status_patched")
        }
        return language.text("patch_hack.status_ready")
    }

    private var statusBadgeColor: Color {
        if !appState.isSupported || (appState.kernelExploitApplicable && appState.exploitStatus.isFailed) {
            return PatchHackPalette.restoreText
        }
        if needsSystemAccessBeforePatch || isWorking || isScanning || appState.kernelExploitRunning {
            return PatchHackPalette.warnAmber
        }
        return PatchHackPalette.neon
    }

    var body: some View {
        ZStack {
            emeraldBackdrop

            VStack(spacing: 0) {
                topBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 14) {
                        heroCard
                        keyLicenseCard
                        targetsCard
                        actionButtons
                        onlineUpdateCard
                        infoCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await waitForExploitThenInspectIfNeeded(userInitiated: true)
                    guard containerInspectionAllowed else { return }
                    await refreshInspectionAsync()
                    if onlineUpdateEnabled {
                        await checkOnlineUpdate(force: true, silent: true)
                    }
                }
            }
        }
        .overlay {
            if let overlay {
                overlayModal(overlay)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if showOnlinePasswordModal {
                onlinePasswordModal
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: overlay)
        .animation(.easeInOut(duration: 0.2), value: showOnlinePasswordModal)
        .preferredColorScheme(.dark)
        .tint(PatchHackPalette.neon)
        .onAppear {
            scheduleInspectionIfReady()
            onlineStatus = AOVPatchService.currentPayloadStatus()
            if onlineUpdateEnabled && !didInitialOnlineCheck {
                didInitialOnlineCheck = true
                Task {
                    await checkOnlineUpdate(force: false, silent: true)
                }
            }
        }
        .onChange(of: onlineUpdateEnabled) { _ in
            onlineStatus = AOVPatchService.currentPayloadStatus()
            onlineNote = nil
        }
        .onChange(of: appState.exploitStatus) { status in
            if status.isSuccess {
                refreshInspection()
            }
        }
    }

    private var keyLicenseCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PatchHackPalette.neon)
                Text("ลิขสิทธิ์คีย์")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PatchHackPalette.textPrimary)
                Spacer()
                if !keyAuth.keyExpire.isEmpty {
                    let expired = keyExpirePassed(keyAuth.keyExpire)
                    Text(expired ? "หมดอายุแล้ว: \(keyAuth.keyExpire)" : "หมดอายุ: \(keyAuth.keyExpire)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(expired ? Color.white : PatchHackPalette.neon)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(expired ? Color(red: 0.86, green: 0.12, blue: 0.18) : PatchHackPalette.neonDim)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(expired ? Color(red: 1.0, green: 0.42, blue: 0.45) : PatchHackPalette.neonBorder, lineWidth: 1)
                        )
                }
            }

            HStack(spacing: 8) {
                Text(keyAuth.deviceKey.isEmpty ? "ยืนยันแล้ว" : keyAuth.deviceKey)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(PatchHackPalette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                Button {
                    keyAuth.copyKey()
                    overlay = .info(
                        title: "คัดลอกคีย์แล้ว",
                        message: keyAuth.deviceKey.isEmpty ? "คัดลอกคีย์ไปยังคลิปบอร์ดแล้ว" : keyAuth.deviceKey
                    )
                } label: {
                    Text("คัดลอกคีย์")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PatchHackPalette.neon)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PatchHackPalette.neonDim)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                        )
                }

                Button {
                    keyAuth.logoutKey()
                } label: {
                    Text("เปลี่ยนคีย์")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PatchHackPalette.restoreText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PatchHackPalette.restoreBg)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(PatchHackPalette.restoreBorder, lineWidth: 1)
                        )
                }
            }
        }
        .padding(14)
        .background(PatchHackPalette.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PatchHackPalette.cardBorder, lineWidth: 1)
        )
    }

    private var emeraldBackdrop: some View {
        ZStack {
            PatchHackPalette.background
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    PatchHackPalette.neon.opacity(0.16),
                    PatchHackPalette.neon.opacity(0.04),
                    Color.clear
                ],
                center: UnitPoint(x: 0.25, y: 0.14),
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: [
                    PatchHackPalette.neon.opacity(0.11),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.56),
                startRadius: 10,
                endRadius: 280
            )
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Menu {
                Button {
                    scheduleInspectionIfReady(userInitiated: true)
                } label: {
                    Label(language.text("patch_hack.rescan"), systemImage: "arrow.clockwise")
                }

                Divider()

                Button(action: onOpenFiles) {
                    Label(language.text("tab.files"), systemImage: "folder.fill")
                }

                Button(action: onOpenFullHub) {
                    Label(language.text("patch_hack.open_3105_hub"), systemImage: "square.grid.2x2.fill")
                }

                Divider()

                Button(action: onOpenLogs) {
                    Label(language.text("logs.title"), systemImage: "apple.terminal")
                }

                Button(action: onOpenSettings) {
                    Label(language.text("settings.title"), systemImage: "gearshape.fill")
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(PatchHackPalette.neonDim)
                        .overlay(
                            Circle()
                                .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                        )
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PatchHackPalette.neon)
                }
                .frame(width: 40, height: 40)
            }
            .accessibilityLabel(language.text("settings.title"))

            Spacer()

            Text(language.text("patch_hack.title"))
                .font(.headline.weight(.bold))
                .foregroundStyle(PatchHackPalette.textPrimary)

            Spacer()

            Menu {
                ForEach(AppLanguage.allCases) { option in
                    Button {
                        languageCode = option.rawValue
                    } label: {
                        HStack {
                            Text(option.displayName)
                            if languageCode == option.rawValue {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.system(size: 13, weight: .semibold))
                    Text(language.displayName)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(PatchHackPalette.neon)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(
                    Capsule(style: .continuous)
                        .fill(PatchHackPalette.neonDim.opacity(0.85))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                        )
                )
            }
            .accessibilityLabel(language.text("settings.language"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var heroCard: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle()
                        .fill(PatchHackPalette.neonDim)
                        .overlay(
                            Circle()
                                .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1.2)
                        )
                    if let customIcon = heroBrandImage {
                        Image(uiImage: customIcon)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 56)
                            .clipShape(Circle())
                    } else {
                        AppLogo(size: 46)
                            .clipShape(Circle())
                    }
                }
                .frame(width: 60, height: 60)
                .shadow(color: PatchHackPalette.neon.opacity(0.28), radius: 14, y: 4)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(language.text("patch_hack.title"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(PatchHackPalette.textPrimary)

                        Spacer(minLength: 4)

                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusBadgeColor)
                                .frame(width: 7, height: 7)
                            Text(statusBadgeText)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(statusBadgeColor)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(statusBadgeColor.opacity(0.14))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(statusBadgeColor.opacity(0.38), lineWidth: 1)
                                )
                        )
                    }

                    Text(language.text("patch_hack.subtitle"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(PatchHackPalette.neon)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(deviceIdentifierLabel)
                        .font(.caption2.monospaced())
                        .foregroundStyle(PatchHackPalette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Rectangle()
                .fill(PatchHackPalette.cardBorder)
                .frame(height: 1)

            HStack(spacing: 10) {
                hardwareChip(icon: "iphone", text: "iOS \(AppInfo.osVersion)")
                hardwareChip(icon: "cpu", text: AppInfo.machineName)
                Spacer()
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(PatchHackPalette.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(PatchHackPalette.cardBorder, lineWidth: 1)
                )
        )
    }

    private func hardwareChip(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(PatchHackPalette.neon)
            Text(text)
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(PatchHackPalette.textMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(PatchHackPalette.chipBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(PatchHackPalette.chipBorder, lineWidth: 1)
                )
        )
    }

    private var targetsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("patch_hack.targets"))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(PatchHackPalette.textPrimary)
                    Text(language.text("patch_hack.selected_summary", Int64(selectedCount), Int64(targets.count)))
                        .font(.caption)
                        .foregroundStyle(PatchHackPalette.textMuted)
                }

                Spacer()

                Button {
                    if areAllSelected {
                        selectedTargetIDs.removeAll()
                    } else {
                        selectedTargetIDs = Set(targets.map(\.id))
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: areAllSelected ? "xmark.circle" : "checkmark.circle")
                            .font(.caption.weight(.semibold))
                        Text(language.text(areAllSelected ? "patch.deselect_all" : "patch.select_all"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(PatchHackPalette.neon)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(PatchHackPalette.neonDim)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }

            ForEach(targets) { target in
                targetRow(target)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(PatchHackPalette.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(PatchHackPalette.cardBorder, lineWidth: 1)
                )
        )
    }

    private func targetRow(_ target: AOVPatchTarget) -> some View {
        let isSelected = selectedTargetIDs.contains(target.id)
        return Button {
            if isSelected {
                selectedTargetIDs.remove(target.id)
            } else {
                selectedTargetIDs.insert(target.id)
            }
        } label: {
            HStack(spacing: 12) {
                Text(target.badge)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PatchHackPalette.neon)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(PatchHackPalette.neonDim)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                            )
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text(target.nameKey))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PatchHackPalette.textPrimary)
                        .lineLimit(1)

                    Text(target.bundleID)
                        .font(.caption2.monospaced())
                        .foregroundStyle(PatchHackPalette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if inspection.isApplied {
                        Text(language.text("patch_hack.target_applied"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(PatchHackPalette.neon)
                    } else if !inspection.isInstalled && !isScanning {
                        Text(language.text("patch_hack.target_not_detected"))
                            .font(.caption2)
                            .foregroundStyle(PatchHackPalette.warnAmber)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isSelected ? PatchHackPalette.neon : PatchHackPalette.textMuted.opacity(0.6))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(PatchHackPalette.cardInner)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isSelected ? PatchHackPalette.neon.opacity(0.72) : PatchHackPalette.cardBorder,
                                lineWidth: isSelected ? 1.4 : 1
                            )
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            if needsSystemAccessBeforePatch {
                Button(action: prepareSystemAccess) {
                    HStack(spacing: 8) {
                        if appState.kernelExploitRunning {
                            ProgressView()
                                .tint(PatchHackPalette.neon)
                        } else {
                            Image(systemName: "lock.open.fill")
                                .font(.body.weight(.bold))
                        }
                        Text(language.text("patch_hack.prepare_system_button"))
                            .font(.headline.weight(.bold))
                    }
                    .foregroundStyle(PatchHackPalette.neon)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(PatchHackPalette.neonDim)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1.2)
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(isWorking || appState.kernelExploitRunning)

                Text(language.text("patch_hack.prepare_system_hint"))
                    .font(.caption)
                    .foregroundStyle(PatchHackPalette.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: applySelectedPatch) {
                HStack(spacing: 8) {
                    if isWorking {
                        ProgressView()
                            .tint(Color.black)
                    } else {
                        Image(systemName: "bolt.shield.fill")
                            .font(.body.weight(.bold))
                    }
                    Text(language.text("patch_hack.apply_button", Int64(selectedCount)))
                        .font(.headline.weight(.bold))
                }
                .foregroundStyle(Color(red: 0.015, green: 0.08, blue: 0.04))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(
                    LinearGradient(
                        colors: selectedCount > 0
                            ? [PatchHackPalette.neonBright, PatchHackPalette.neon]
                            : [PatchHackPalette.chipBg, PatchHackPalette.chipBg],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .shadow(
                    color: selectedCount > 0 ? PatchHackPalette.neon.opacity(0.32) : .clear,
                    radius: 16,
                    y: 6
                )
                .opacity(patchAllowed ? 1.0 : 0.55)
            }
            .buttonStyle(.plain)
            .disabled(!patchAllowed)

            Button(action: restoreOriginalFiles) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.body.weight(.bold))
                    Text(language.text("patch_hack.restore_button", Int64(max(selectedCount, 1))))
                        .font(.headline.weight(.bold))
                }
                .foregroundStyle(PatchHackPalette.restoreText)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(PatchHackPalette.restoreBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(PatchHackPalette.restoreBorder, lineWidth: 1.1)
                        )
                )
                .opacity(isWorking ? 0.55 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
        }
    }

    private var onlineSourceLabel: String {
        if !onlineUpdateEnabled {
            return language.text("patch_hack.online_source_bundled", onlineStatus.versionLabel)
        }
        switch onlineStatus.source {
        case .cachedOnline:
            return language.text("patch_hack.online_source_remote", onlineStatus.versionLabel)
        case .bundled:
            return language.text("patch_hack.online_source_bundled", onlineStatus.versionLabel)
        }
    }

    private var onlineToggleBinding: Binding<Bool> {
        Binding(
            get: { onlineUpdateEnabled },
            set: { newValue in
                if newValue {
                    openOnlinePasswordPrompt()
                } else {
                    onlineUpdateEnabled = false
                    onlineNote = nil
                }
            }
        )
    }

    private func openOnlinePasswordPrompt() {
        onlinePasswordInput = ""
        onlinePasswordError = nil
        isVerifyingOnlinePassword = false
        showOnlinePasswordModal = true
    }

    private var onlineUpdateCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(PatchHackPalette.neonDim)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                        )
                    Image(systemName: "icloud.and.arrow.down.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PatchHackPalette.neon)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("patch_hack.online_title"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PatchHackPalette.textPrimary)
                    Text(onlineSourceLabel)
                        .font(.caption2.monospaced())
                        .foregroundStyle(PatchHackPalette.neon)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Toggle("", isOn: onlineToggleBinding)
                    .labelsHidden()
                    .tint(PatchHackPalette.neon)
            }

            HStack(spacing: 10) {
                Text(onlineNote ?? language.text(onlineUpdateEnabled ? "patch_hack.online_auto_desc" : "patch_hack.online_off_desc"))
                    .font(.caption)
                    .foregroundStyle(PatchHackPalette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                Button {
                    if !onlineUpdateEnabled {
                        openOnlinePasswordPrompt()
                        return
                    }
                    Task {
                        await checkOnlineUpdate(force: true, silent: false)
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isCheckingOnline {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(PatchHackPalette.neon)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.bold))
                        }
                        Text(language.text(isCheckingOnline ? "patch_hack.online_checking" : "patch_hack.online_check_btn"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(PatchHackPalette.neon)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(PatchHackPalette.neonDim)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(isCheckingOnline || isWorking)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(PatchHackPalette.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(PatchHackPalette.cardBorder, lineWidth: 1)
                )
        )
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(language.text("patch_hack.info_title"))
                .font(.headline.weight(.bold))
                .foregroundStyle(PatchHackPalette.textPrimary)

            infoStep(number: "01", text: language.text("patch_hack.info_step_1"))
            infoStep(number: "02", text: language.text("patch_hack.info_step_2"))
            infoStep(number: "03", text: language.text("patch_hack.info_step_3"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(PatchHackPalette.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(PatchHackPalette.cardBorder, lineWidth: 1)
                )
        )
    }

    private func infoStep(number: String, text: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(number)
                .font(.caption2.monospaced().weight(.bold))
                .foregroundStyle(PatchHackPalette.neon)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(PatchHackPalette.neonDim)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                        )
                )

            Text(text)
                .font(.subheadline)
                .foregroundStyle(PatchHackPalette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// iOS 26+ needs live sandbox escape before MCM/metadata scans make sense.
    private var containerInspectionAllowed: Bool {
        if !appState.isSupported { return true }
        if !appState.kernelExploitApplicable { return true }
        if appState.kernelExploitRunning { return false }
        if KernelExploit.requiresSandboxEscape, !appState.exploitStatus.isSuccess {
            return false
        }
        return true
    }

    private func scheduleInspectionIfReady(userInitiated: Bool = false) {
        if containerInspectionAllowed {
            refreshInspection()
            return
        }
        guard userInitiated else { return }
        Task { await waitForExploitThenInspectIfNeeded(userInitiated: true) }
    }

    @MainActor
    private func waitForExploitThenInspectIfNeeded(userInitiated: Bool = false) async {
        guard !containerInspectionAllowed else {
            refreshInspection()
            return
        }
        if userInitiated,
           appState.kernelExploitApplicable,
           !appState.kernelExploitRunning,
           !appState.exploitStatus.isSuccess,
           !appState.exploitStatus.isFailed {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 400_000_000)
            appState.runKernelExploitIfNeeded()
        }
        let major = AppInfo.versionTuple.major
        let maxTicks = major >= 27 ? 7200 : (major >= 26 ? 2400 : 180)
        var ticks = 0
        while !containerInspectionAllowed, ticks < maxTicks {
            try? await Task.sleep(nanoseconds: 250_000_000)
            ticks += 1
        }
        guard containerInspectionAllowed else { return }
        refreshInspection()
    }

    private func refreshInspection() {
        guard containerInspectionAllowed else { return }
        guard !isScanning else { return }
        isScanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = AOVPatchService.inspect()
            DispatchQueue.main.async {
                inspection = result
                isScanning = false
            }
        }
    }

    private func refreshInspectionAsync() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = AOVPatchService.inspect()
                DispatchQueue.main.async {
                    inspection = result
                    continuation.resume()
                }
            }
        }
    }

    @ViewBuilder
    private func overlayModal(_ state: PatchHackOverlay) -> some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                switch state {
                case .loading(let message):
                    ZStack {
                        Circle()
                            .fill(PatchHackPalette.neonDim)
                            .frame(width: 68, height: 68)
                            .overlay(
                                Circle()
                                    .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1.2)
                            )
                        ProgressView()
                            .tint(PatchHackPalette.neonBright)
                            .scaleEffect(1.35)
                    }

                    VStack(spacing: 6) {
                        Text(message)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(PatchHackPalette.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(language.text("patch_hack.loading_hint"))
                            .font(.caption)
                            .foregroundStyle(PatchHackPalette.textMuted)
                            .multilineTextAlignment(.center)
                    }

                case .patchSuccess:
                    ZStack {
                        Circle()
                            .fill(PatchHackPalette.neonDim)
                            .frame(width: 68, height: 68)
                            .overlay(
                                Circle()
                                    .strokeBorder(PatchHackPalette.neon.opacity(0.65), lineWidth: 1.5)
                            )
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(PatchHackPalette.neonBright)
                    }
                    .shadow(color: PatchHackPalette.neon.opacity(0.35), radius: 16, y: 4)

                    VStack(spacing: 6) {
                        Text(language.text("patch_hack.apply_success_title"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(PatchHackPalette.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(language.text("patch_hack.apply_success_message"))
                            .font(.subheadline)
                            .foregroundStyle(PatchHackPalette.textMuted)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        Button {
                            overlay = nil
                            _ = openApplicationForBundleID(AOVPatchTarget.aovVN.bundleID)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "gamecontroller.fill")
                                    .font(.body.weight(.bold))
                                Text(language.text("patch_hack.open_game"))
                                    .font(.headline.weight(.bold))
                            }
                            .foregroundStyle(Color(red: 0.015, green: 0.08, blue: 0.04))
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(
                                LinearGradient(
                                    colors: [PatchHackPalette.neonBright, PatchHackPalette.neon],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .shadow(color: PatchHackPalette.neon.opacity(0.32), radius: 12, y: 4)
                        }
                        .buttonStyle(.plain)

                        Button {
                            overlay = nil
                        } label: {
                            Text(language.text("common.done"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PatchHackPalette.textMuted)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(PatchHackPalette.cardInner)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(PatchHackPalette.cardBorder, lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }

                case .restoreSuccess:
                    ZStack {
                        Circle()
                            .fill(PatchHackPalette.neonDim)
                            .frame(width: 68, height: 68)
                            .overlay(
                                Circle()
                                    .strokeBorder(PatchHackPalette.neon.opacity(0.65), lineWidth: 1.5)
                            )
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(PatchHackPalette.neonBright)
                    }
                    .shadow(color: PatchHackPalette.neon.opacity(0.28), radius: 14, y: 4)

                    VStack(spacing: 6) {
                        Text(language.text("patch_hack.restore_success_title"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(PatchHackPalette.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(language.text("patch_hack.restore_success_message"))
                            .font(.subheadline)
                            .foregroundStyle(PatchHackPalette.textMuted)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        overlay = nil
                    } label: {
                        Text(language.text("common.done"))
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Color(red: 0.015, green: 0.08, blue: 0.04))
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(
                                LinearGradient(
                                    colors: [PatchHackPalette.neonBright, PatchHackPalette.neon],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)

                case .error(let title, let message):
                    ZStack {
                        Circle()
                            .fill(PatchHackPalette.restoreBg)
                            .frame(width: 68, height: 68)
                            .overlay(
                                Circle()
                                    .strokeBorder(PatchHackPalette.restoreBorder, lineWidth: 1.5)
                            )
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(PatchHackPalette.restoreText)
                    }

                    VStack(spacing: 8) {
                        Text(title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(PatchHackPalette.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(PatchHackPalette.textMuted)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        Button {
                            overlay = nil
                            onOpenLogs()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.magnifyingglass")
                                    .font(.subheadline.weight(.bold))
                                Text("ดูบันทึก")
                                    .font(.subheadline.weight(.bold))
                            }
                            .foregroundStyle(PatchHackPalette.neon)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(PatchHackPalette.neonDim)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)

                        Button {
                            overlay = nil
                        } label: {
                            Text(language.text("common.ok"))
                                .font(.headline.weight(.bold))
                                .foregroundStyle(PatchHackPalette.restoreText)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(PatchHackPalette.restoreBg)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(PatchHackPalette.restoreBorder, lineWidth: 1.1)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }

                case .info(let title, let message):
                    ZStack {
                        Circle()
                            .fill(PatchHackPalette.neonDim)
                            .frame(width: 60, height: 60)
                            .overlay(
                                Circle()
                                    .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1.2)
                            )
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(PatchHackPalette.neonBright)
                    }

                    VStack(spacing: 6) {
                        Text(title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(PatchHackPalette.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(PatchHackPalette.textMuted)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        overlay = nil
                    } label: {
                        Text(language.text("common.ok"))
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Color(red: 0.015, green: 0.08, blue: 0.04))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                LinearGradient(
                                    colors: [PatchHackPalette.neonBright, PatchHackPalette.neon],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(PatchHackPalette.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1.2)
                    )
            )
            .shadow(color: Color.black.opacity(0.55), radius: 24, y: 10)
            .padding(.horizontal, 24)
        }
    }

    private var onlinePasswordModal: some View {
        ZStack {
            Color.black.opacity(0.76)
                .ignoresSafeArea()
                .onTapGesture {
                    if !isVerifyingOnlinePassword {
                        showOnlinePasswordModal = false
                    }
                }

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(PatchHackPalette.neonDim)
                        .frame(width: 60, height: 60)
                        .overlay(
                            Circle()
                                .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1.2)
                        )
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(PatchHackPalette.neonBright)
                }

                VStack(spacing: 6) {
                    Text("ปลดล็อกอัปเดตออนไลน์")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(PatchHackPalette.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("รหัสผ่านอัปเดตออนไลน์ดูได้จากแอดมิน")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PatchHackPalette.warnAmber)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(PatchHackPalette.warnAmber.opacity(0.10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(PatchHackPalette.warnAmber.opacity(0.35), lineWidth: 1)
                                )
                        )
                }

                VStack(alignment: .leading, spacing: 6) {
                    TextField("กรอกรหัสผ่านอัปเดตออนไลน์...", text: $onlinePasswordInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .submitLabel(.done)
                        .onSubmit {
                            verifyAndEnableOnlineUpdate()
                        }
                        .font(.subheadline.monospaced())
                        .foregroundStyle(PatchHackPalette.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(PatchHackPalette.cardInner)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            onlinePasswordError == nil ? PatchHackPalette.neonBorder : PatchHackPalette.restoreBorder,
                                            lineWidth: 1.1
                                        )
                                )
                        )
                        .disabled(isVerifyingOnlinePassword)

                    if let error = onlinePasswordError, !error.isEmpty {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(PatchHackPalette.restoreText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        showOnlinePasswordModal = false
                    } label: {
                        Text("ยกเลิก")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PatchHackPalette.textMuted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(PatchHackPalette.cardInner)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(PatchHackPalette.cardBorder, lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isVerifyingOnlinePassword)

                    Button {
                        verifyAndEnableOnlineUpdate()
                    } label: {
                        HStack(spacing: 6) {
                            if isVerifyingOnlinePassword {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(Color(red: 0.015, green: 0.08, blue: 0.04))
                            }
                            Text(isVerifyingOnlinePassword ? "กำลังตรวจสอบ..." : "ยืนยัน")
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Color(red: 0.015, green: 0.08, blue: 0.04))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            LinearGradient(
                                colors: [PatchHackPalette.neonBright, PatchHackPalette.neon],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isVerifyingOnlinePassword)
                }
            }
            .padding(20)
            .frame(maxWidth: 350)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(PatchHackPalette.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(PatchHackPalette.neonBorder, lineWidth: 1.2)
                    )
            )
            .shadow(color: Color.black.opacity(0.60), radius: 24, y: 10)
            .padding(.horizontal, 24)
        }
    }

    private func verifyAndEnableOnlineUpdate() {
        guard !isVerifyingOnlinePassword else { return }
        let entered = onlinePasswordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entered.isEmpty else {
            onlinePasswordError = "กรุณากรอกรหัสผ่านอัปเดตออนไลน์"
            return
        }
        isVerifyingOnlinePassword = true
        onlinePasswordError = nil
        Task {
            let result = await AOVPatchService.verifyOnlineUpdatePassword(entered)
            await MainActor.run {
                isVerifyingOnlinePassword = false
                switch result {
                case .valid:
                    onlineUpdateEnabled = true
                    showOnlinePasswordModal = false
                    onlinePasswordInput = ""
                    onlinePasswordError = nil
                    Task {
                        await checkOnlineUpdate(force: true, silent: false)
                    }
                case .invalid(let msg), .networkError(let msg):
                    onlinePasswordError = msg
                }
            }
        }
    }

    @MainActor
    private func checkOnlineUpdate(force: Bool, silent: Bool) async {
        guard !isCheckingOnline else { return }
        isCheckingOnline = true
        if !silent {
            onlineNote = language.text("patch_hack.online_checking")
        }
        let result = await AOVPatchService.syncOnlinePayload(force: force, timeout: 6.0)
        isCheckingOnline = false
        switch result {
        case .updated(let status):
            onlineStatus = status
            onlineNote = language.text("patch_hack.online_updated_msg", status.versionLabel)
        case .upToDate(let status):
            onlineStatus = status
            if !silent {
                onlineNote = language.text("patch_hack.online_uptodate_msg")
            }
        case .disabled(let status):
            onlineStatus = status
        case .failed(_, let fallback):
            onlineStatus = fallback
            if !silent {
                onlineNote = language.text("patch_hack.online_failed_msg")
            }
        }
    }

    @MainActor
    private func waitForSystemReadyIfNeeded() async -> String? {
        if !appState.isSupported {
            return "ยังไม่รองรับเวอร์ชัน \(appState.unsupportedMessage ?? AppInfo.osVersion)"
        }
        if appState.exploitStatus.isSuccess || !appState.kernelExploitApplicable {
            return nil
        }
        if appState.exploitStatus.isFailed {
            return "เปิดสิทธิ์บนเครื่องนี้ไม่สำเร็จ ให้ปิดแอปจากหน้าต่างล่าสุดแล้วลองเปิดใหม่"
        }

        let major = AppInfo.versionTuple.major
        let waitHint = major >= 27
            ? "กำลังเปิดสิทธิ์ (Terminus)…\nรีบูตแล้วรอ ~2 นาทีหลังปลดล็อก\nอย่าปิดแอป (อาจใช้เวลา 1–5 นาที)"
            : "กำลังเปิดสิทธิ์ระบบ...\nกรุณาเปิดหน้าจอค้างไว้"
        overlay = .loading(waitHint)
        await Task.yield()
        try? await Task.sleep(nanoseconds: 500_000_000)

        if !appState.kernelExploitRunning {
            appState.runKernelExploitIfNeeded()
        }

        if appState.kernelExploitRunning {
            let maxTicks = major >= 27 ? 7200 : (major >= 26 ? 2400 : 180)
            var ticks = 0
            while appState.kernelExploitRunning && ticks < maxTicks {
                try? await Task.sleep(nanoseconds: 250_000_000)
                ticks += 1
            }
            if appState.kernelExploitRunning {
                if major >= 27 {
                    return "เริ่มระบบนานเกิน 10 นาที ให้ปิดแอปจากหน้าต่างล่าสุดแล้วเปิดใหม่"
                }
                if major >= 26 {
                    return "เริ่มระบบนานเกิน 5 นาที ให้ปิดแอปจากหน้าต่างล่าสุดแล้วเปิดใหม่"
                }
                return "เริ่มระบบนานเกิน 45 วินาที ให้ปิดแอปจากหน้าต่างล่าสุดแล้วเปิดใหม่"
            }
        }
        if appState.kernelExploitApplicable && appState.exploitStatus.isFailed {
            return "เปิดสิทธิ์บนเครื่องนี้ไม่สำเร็จ ให้ปิดแอปจากหน้าต่างล่าสุดแล้วลองเปิดใหม่"
        }
        return nil
    }

    private func prepareSystemAccess() {
        guard !isWorking, !appState.kernelExploitRunning else { return }
        isWorking = true
        Task {
            if let blockerMessage = await waitForSystemReadyIfNeeded() {
                await MainActor.run {
                    isWorking = false
                    overlay = .error(
                        title: language.text("patch_hack.apply_failed_title"),
                        message: blockerMessage
                    )
                }
                return
            }
            await MainActor.run {
                isWorking = false
                overlay = nil
                scheduleInspectionIfReady(userInitiated: true)
            }
        }
    }

    private func syncOnlinePayloadIfNeeded(_ useOnline: Bool) async {
        guard useOnline else { return }
        let syncResult = await AOVPatchService.syncOnlinePayload(force: false, timeout: 4.5)
        await MainActor.run {
            switch syncResult {
            case .updated(let status):
                onlineStatus = status
                onlineNote = language.text("patch_hack.online_updated_msg", status.versionLabel)
            case .upToDate(let status), .disabled(let status):
                onlineStatus = status
            case .failed(_, let fallback):
                onlineStatus = fallback
            }
        }
    }

    private func applySelectedPatch() {
        guard !isWorking, selectedTargetIDs.contains(AOVPatchTarget.aovVN.id) else { return }
        guard !needsSystemAccessBeforePatch else {
            overlay = .error(
                title: language.text("patch_hack.apply_failed_title"),
                message: language.text("patch_hack.need_system_before_patch")
            )
            return
        }
        isWorking = true
        let useOnline = onlineUpdateEnabled
        overlay = .loading(language.text(useOnline ? "patch_hack.loading_patch_online" : "patch_hack.loading_patch"))
        Task {
            await syncOnlinePayloadIfNeeded(useOnline)

            let (outcome, refreshedStatus) = await Task.detached(priority: .userInitiated) {
                let applyResult: Result<AOVPatchOutcome, Error> = Result {
                    try AOVPatchService.apply()
                }
                let status = AOVPatchService.currentPayloadStatus()
                return (applyResult, status)
            }.value
            await MainActor.run {
                isWorking = false
                onlineStatus = refreshedStatus
                switch outcome {
                case .success(let patchOutcome):
                    inspection = AOVTargetInspection(
                        isInstalled: true,
                        isApplied: true,
                        matchedPaths: patchOutcome.patchedPaths
                    )
                    overlay = .patchSuccess
                case .failure(let error as AOVPatchError):
                    overlay = .error(
                        title: language.text("patch_hack.apply_failed_title"),
                        message: error.localizedDescription(language: language)
                    )
                case .failure(let error):
                    overlay = .error(
                        title: language.text("patch_hack.apply_failed_title"),
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func restoreOriginalFiles() {
        guard !isWorking else { return }
        guard !needsSystemAccessBeforePatch else {
            overlay = .error(
                title: language.text("patch_hack.restore_failed_title"),
                message: language.text("patch_hack.need_system_before_patch")
            )
            return
        }
        isWorking = true
        overlay = .loading(language.text("patch_hack.loading_restore"))
        Task {
            let (outcome, updatedInspection) = await Task.detached(priority: .userInitiated) {
                let restoreResult: Result<Void, Error> = Result {
                    try AOVPatchService.restore()
                }
                let inspected: AOVTargetInspection?
                if case .success = restoreResult {
                    inspected = AOVPatchService.inspect()
                } else {
                    inspected = nil
                }
                return (restoreResult, inspected)
            }.value

            await MainActor.run {
                isWorking = false
                if let updatedInspection {
                    inspection = updatedInspection
                }
                switch outcome {
                case .success:
                    overlay = .restoreSuccess
                case .failure(let error as AOVPatchError):
                    overlay = .error(
                        title: language.text("patch_hack.restore_failed_title"),
                        message: error.localizedDescription(language: language)
                    )
                case .failure(let error):
                    overlay = .error(
                        title: language.text("patch_hack.restore_failed_title"),
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func keyExpirePassed(_ raw: String) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Bangkok")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        guard let date = formatter.date(from: raw) else { return false }
        return date < Date()
    }
}

private enum PatchHackOverlay: Equatable {
    case loading(String)
    case patchSuccess
    case restoreSuccess
    case error(title: String, message: String)
    case info(title: String, message: String)
}
