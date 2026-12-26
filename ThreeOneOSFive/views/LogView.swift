import SwiftUI

struct LogView: View {
    @ObservedObject var appLog = AppLog.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguage) private var language
    @State private var copied = false
    @State private var sending = false
    @State private var sendStatus = ""

    private var shareText: String {
        var lines: [String] = []
        lines.append("3105 Log")
        lines.append("iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) — \(AppInfo.machineName)")
        lines.append("Generated: \(Date())")
        lines.append("")
        lines.append(contentsOf: appLog.entries)
        return lines.joined(separator: "\n")
    }

    private func sendLog() {
        guard !sending else { return }
        sending = true
        sendStatus = language.text("logs.sending")
        Task {
            let result = await ClientLogSender.send(reason: "manual")
            await MainActor.run {
                sending = false
                sendStatus = result
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.consoleBackground
                    .ignoresSafeArea()

                if appLog.entries.isEmpty {
                    VStack(spacing: 14) {
                        AppRowIcon(
                            systemName: "apple.terminal",
                            tint: AppTheme.accent,
                            symbolSize: 24,
                            frameSize: 58
                        )
                        Text(language.text("logs.empty_title"))
                            .font(.title3.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(language.text("logs.empty_message"))
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(28)
                    .frame(maxWidth: 400)
                    .obsidianCard(cornerRadius: 20, elevated: false, topAccent: true)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(appLog.entries.enumerated()), id: \.offset) { index, entry in
                                    VStack(spacing: 0) {
                                        Text(entry)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(logEntryColor(entry))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.vertical, 11)

                                        if index < appLog.entries.count - 1 {
                                            Rectangle()
                                                .fill(AppTheme.cardBorder.opacity(0.65))
                                                .frame(height: 1)
                                        }
                                    }
                                    .id(index)
                                    .accessibilityLabel(language.text("accessibility.log_entry", Int64(index + 1), entry))
                                }
                            }
                            .padding(AppTheme.pageInset)
                        }
                        .onChange(of: appLog.entries.count) { count in
                            guard count > 0 else { return }
                            if reduceMotion {
                                proxy.scrollTo(count - 1, anchor: .bottom)
                            } else {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(count - 1, anchor: .bottom)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(language.text("logs.title"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if !sendStatus.isEmpty {
                        Text(sendStatus)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    Button(action: sendLog) {
                        Text(sending ? language.text("logs.sending") : language.text("logs.send"))
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(sending)
                }
                .padding(.horizontal, AppTheme.pageInset)
                .padding(.vertical, 10)
                .background(AppTheme.consoleBackground.opacity(0.96))
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(language.text("logs.clear"), role: .destructive) { appLog.entries.removeAll() }
                        .disabled(appLog.entries.isEmpty)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = shareText
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(appLog.entries.isEmpty)
                    .accessibilityLabel(language.text("logs.copy"))

                    ShareLink(item: shareText) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(appLog.entries.isEmpty)
                    .accessibilityLabel(language.text("logs.share"))

                    Button(language.text("common.done")) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(AppTheme.accent)
    }

    private func logEntryColor(_ entry: String) -> Color {
        let lower = entry.lowercased()
        if lower.contains("error") || lower.contains("fail") || lower.contains("invalid") {
            return AppTheme.errRed
        }
        if lower.contains("warn") {
            return AppTheme.warnAmber
        }
        if lower.contains("success") || lower.contains("done") || lower.contains("ok") || lower.contains("completed") {
            return AppTheme.okGreen
        }
        return AppTheme.textPrimary
    }
}
