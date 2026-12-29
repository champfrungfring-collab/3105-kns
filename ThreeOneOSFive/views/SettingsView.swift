import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var appState: AppState
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.vietnamese.rawValue
    @AppStorage(FeatureVisibility.cleanerStorageKey) private var cleanerEnabled = true
    @AppStorage(FeatureVisibility.developerModeStorageKey)
    private var developerModeEnabled = false
    @AppStorage(ExploitPreferences.peV1FastSearchKey) private var peV1FastSearch = false
    @AppStorage(ExploitPreferences.verboseExploitLogKey) private var verboseExploitLog = true
    @State private var sendingLog = false
    @State private var logSendStatus = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        AppLogo(size: 54)

                        VStack(alignment: .leading, spacing: 5) {
                            Text("3105")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            ObsidianBadge(
                                text: language.text("common.version", appVersion),
                                foreground: AppTheme.accent,
                                background: AppTheme.accentDim
                            )
                        }
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)

                Section {
                    Picker(language.text("settings.language"), selection: $languageCode) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.vertical, 2)
                } header: {
                    Text(language.text("settings.language"))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)

                Section {
                    Toggle(isOn: $cleanerEnabled) {
                        Label {
                            Text(language.text("tab.cleaner"))
                                .foregroundStyle(AppTheme.textPrimary)
                        } icon: {
                            Image(systemName: "sparkles")
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                    Toggle(isOn: $developerModeEnabled) {
                        Label {
                            Text(language.text("settings.developer_mode"))
                                .foregroundStyle(AppTheme.textPrimary)
                        } icon: {
                            Image(systemName: "hammer.fill")
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                } header: {
                    Text(language.text("dashboard.features"))
                        .foregroundStyle(AppTheme.textMuted)
                } footer: {
                    Text(language.text("settings.developer_mode_footer"))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)

                Section {
                    LabeledContent {
                        Text(SandboxAccess.backend.displayName)
                            .font(.caption.monospaced())
                            .foregroundStyle(AppTheme.textMuted)
                    } label: {
                        Text(language.text("settings.exploit_engine"))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    if AirLiftService.canConnectOnCurrentOS {
                        NavigationLink {
                            AirLiftView(wrapsInNavigation: false)
                        } label: {
                            Label {
                                Text(language.text("airlift.title"))
                                    .foregroundStyle(AppTheme.textPrimary)
                            } icon: {
                                Image(systemName: "link")
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                    }
                    if ExploitPreferences.showsPeV1FastSearchToggle {
                        Toggle(isOn: $peV1FastSearch) {
                            Label {
                                Text(language.text("settings.exploit_fast_search"))
                                    .foregroundStyle(AppTheme.textPrimary)
                            } icon: {
                                Image(systemName: "hare.fill")
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                    }
                    Toggle(isOn: $verboseExploitLog) {
                        Label {
                            Text(language.text("settings.exploit_verbose_log"))
                                .foregroundStyle(AppTheme.textPrimary)
                        } icon: {
                            Image(systemName: "text.alignleft")
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                } header: {
                    Text(language.text("settings.exploit_section"))
                        .foregroundStyle(AppTheme.textMuted)
                } footer: {
                    Text(exploitSectionFooter)
                        .foregroundStyle(AppTheme.textMuted)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)

                if WallpaperFeatureSupportPolicy.isSupported(
                    major: AppInfo.versionTuple.major
                ) {
                    Section {
                        NavigationLink {
                            WallpaperResetSettingsView()
                        } label: {
                            Label {
                                Text(language.text("wallpaper.reset"))
                                    .foregroundStyle(AppTheme.textPrimary)
                            } icon: {
                                Image(systemName: "arrow.counterclockwise")
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                    } header: {
                        Text(language.text("tab.wallpapers"))
                            .foregroundStyle(AppTheme.textMuted)
                    } footer: {
                        Text(language.text("wallpaper.reset_settings_footer"))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                    .listRowBackground(AppTheme.cardBackground)
                    .listRowSeparatorTint(AppTheme.cardBorder)
                }

                Section {
                    LabeledContent {
                        Text(AppInfo.displayMachineName)
                            .foregroundStyle(AppTheme.textMuted)
                    } label: {
                        Text(language.text("dashboard.hardware_model"))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    LabeledContent {
                        Text("\(AppInfo.osVersion) (\(AppInfo.osBuild))")
                            .font(.subheadline.monospaced())
                            .foregroundStyle(AppTheme.textMuted)
                    } label: {
                        Text(language.text("settings.ios_version"))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                } header: {
                    Text(language.text("common.device"))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)

                Section {
                    HStack {
                        Text(language.text("settings.current_version"))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        ObsidianBadge(
                            text: language.text(appState.isSupported ? "settings.supported" : "settings.unsupported"),
                            systemImage: appState.isSupported ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                            foreground: appState.isSupported ? AppTheme.okGreen : AppTheme.errRed,
                            background: appState.isSupported ? AppTheme.okBackground : AppTheme.errBackground
                        )
                    }
                    LabeledContent {
                        Text(ExploitSupportPolicy.verifiedIOS17Range)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(AppTheme.textMuted)
                    } label: {
                        Text("iOS 17").foregroundStyle(AppTheme.textPrimary)
                    }
                    LabeledContent {
                        Text(ExploitSupportPolicy.verifiedIOS18Range)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(AppTheme.textMuted)
                    } label: {
                        Text("iOS 18").foregroundStyle(AppTheme.textPrimary)
                    }
                    LabeledContent {
                        Text(ExploitSupportPolicy.verifiedIOS26Range)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(AppTheme.textMuted)
                    } label: {
                        Text("iOS 26").foregroundStyle(AppTheme.textPrimary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("iOS 27.0")
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        ForEach(ExploitSupportPolicy.verifiedIOS27Builds, id: \.build) { version in
                            Text(versionLabel(version))
                                .font(.caption.monospaced())
                                .foregroundStyle(AppTheme.textMuted)
                        }
                        Text("iOS \(ExploitSupportPolicy.verifiedIOS27PointReleases)")
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.top, 4)
                        ForEach(ExploitSupportPolicy.verifiedIOS27ReleaseBuilds, id: \.build) { entry in
                            Text("\(entry.semver) · \(entry.build)")
                                .font(.caption.monospaced())
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text(language.text("settings.verified_versions"))
                        .foregroundStyle(AppTheme.textMuted)
                } footer: {
                    Text(language.text("settings.supported_versions_footer"))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)

                Section {
                    Button {
                        guard !sendingLog else { return }
                        sendingLog = true
                        logSendStatus = language.text("logs.sending")
                        Task {
                            let result = await ClientLogSender.send(reason: "manual")
                            await MainActor.run {
                                sendingLog = false
                                logSendStatus = result
                            }
                        }
                    } label: {
                        Label {
                            Text(sendingLog ? language.text("logs.sending") : language.text("logs.send"))
                                .foregroundStyle(AppTheme.textPrimary)
                        } icon: {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                    .disabled(sendingLog)
                    if !logSendStatus.isEmpty {
                        Text(logSendStatus)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textMuted)
                    }
                } header: {
                    Text(language.text("logs.title"))
                        .foregroundStyle(AppTheme.textMuted)
                } footer: {
                    Text(language.text("logs.send_footer"))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)

                Section {
                    creditsRow(
                        name: "KOENIGSEGG-KNS",
                        role: language.text("social.telegram_role"),
                        url: "https://t.me/koenigseggadmin"
                    )
                } header: {
                    Text(language.text("settings.social_media"))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .listRowBackground(AppTheme.cardBackground)
                .listRowSeparatorTint(AppTheme.cardBorder)
            }
            .obsidianGroupedList()
            .tint(AppTheme.accent)
            .navigationTitle(language.text("settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { settingsToolbar }
        }
        .preferredColorScheme(.dark)
    }

    @ToolbarContentBuilder
    private var settingsToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Button(language.text("common.done")) { dismiss() }
                .fontWeight(.semibold)
                .foregroundStyle(AppTheme.accent)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "AppReleaseDisplayVersion") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "1.0"
    }

    private var exploitSectionFooter: String {
        if SandboxAccess.needsAirLift || AirLiftService.usesAirLiftHomeMode {
            return language.text("airlift.settings_footer")
        }
        return language.text("settings.exploit_section_footer")
    }

    private func versionLabel(
        _ version: (beta: Int, publicBeta: Int?, build: String)
    ) -> String {
        if let publicBeta = version.publicBeta {
            return language.text(
                "settings.developer_public_beta_build",
                Int64(version.beta),
                Int64(publicBeta),
                version.build
            )
        }
        return language.text(
            "settings.developer_beta_build",
            Int64(version.beta),
            version.build
        )
    }

    @ViewBuilder
    private func creditsRow(name: String, role: String, url: String) -> some View {
        if let destination = URL(string: url) {
            Link(destination: destination) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name)
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(role)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AppTheme.accentDim.opacity(0.65))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(AppTheme.accent.opacity(0.32), lineWidth: 1)
                                )
                        )
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(language.text("accessibility.open_profile", name))
        }
    }
}
