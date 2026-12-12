import AppKit
import SwiftUI

struct StatusPanelView: View {
    @ObservedObject var model: CodexMonitorModel
    let onPreferredHeightChange: (CGFloat) -> Void
    @AppStorage(LimitDisplayMode.storageKey) private var limitDisplayModeRaw = LimitDisplayMode.remaining.rawValue
    @AppStorage(MenuBarDisplayVersion.storageKey) private var menuBarDisplayVersionRaw = MenuBarDisplayVersion.version1.rawValue
    @AppStorage(FiveHourUsagePreference.storageKey) private var showFiveHourUsage = false
    @AppStorage(MenuBarResetTimePreference.storageKey) private var showMenuBarResetTimes = false
    @AppStorage(DockIconPreference.showDockIconKey) private var showDockIcon = false
    @AppStorage(DockIconPreference.showDockValuesKey) private var showDockValues = false
    @ObservedObject private var launchAtLogin = LaunchAtLoginPreference.shared
    @ObservedObject private var updater = UpdateChecker.shared
    @State private var showSettings = false
    @State private var showFooterUpToDate = false
    @State private var headerHeight: CGFloat = 0
    @State private var dashboardContentHeight: CGFloat = 0
    @State private var settingsContentHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    @State private var lastReportedHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    headerHeight = height
                    reportPreferredHeight()
                }

            Divider().opacity(0.5)

            ZStack {
                if showSettings {
                    ScrollView {
                        settingsContent
                            .padding(.horizontal, 12)
                            .padding(.top, 10)
                            .padding(.bottom, 12)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                settingsContentHeight = height
                                reportPreferredHeight()
                            }
                    }
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
                } else {
                    ScrollView {
                        content
                            .padding(.horizontal, 12)
                            .padding(.top, 10)
                            .padding(.bottom, 12)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                dashboardContentHeight = height
                                reportPreferredHeight()
                            }
                    }
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .animation(.snappy(duration: 0.24), value: showSettings)

            Divider().opacity(0.5)

            footer
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    footerHeight = height
                    reportPreferredHeight()
                }
        }
        .frame(width: StatusPanelLayout.width)
        .preferredColorScheme(.dark)
        .onChange(of: limitDisplayModeRaw) { _, _ in
            model.updateMenuBarTitleForDisplayModeChange()
        }
        .onChange(of: menuBarDisplayVersionRaw) { _, _ in
            model.updateMenuBarTitleForDisplayModeChange()
        }
        .onChange(of: showFiveHourUsage) { _, _ in
            model.updateMenuBarTitleForDisplayModeChange()
            notifyDockSettingsChanged()
        }
        .onChange(of: showMenuBarResetTimes) { _, _ in
            model.updateMenuBarTitleForDisplayModeChange()
        }
        .onChange(of: showDockIcon) { _, _ in
            notifyDockSettingsChanged()
        }
        .onChange(of: showDockValues) { _, _ in
            notifyDockSettingsChanged()
        }
        .onChange(of: showSettings) { _, _ in
            reportPreferredHeight()
        }
        .onAppear {
            launchAtLogin.refresh()
        }
    }

    private func reportPreferredHeight() {
        let contentHeight = showSettings ? settingsContentHeight : dashboardContentHeight
        guard headerHeight > 0, contentHeight > 0, footerHeight > 0 else { return }

        let dividerHeights: CGFloat = 2
        let preferredHeight = ceil(headerHeight + contentHeight + footerHeight + dividerHeights)
        guard abs(lastReportedHeight - preferredHeight) > 0.5 else { return }

        lastReportedHeight = preferredHeight
        onPreferredHeightChange(preferredHeight)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.codexSnapshot == nil, model.codexMessage == nil {
                EmptyStatusView(message: "Codex should be installed and logged in.")
            }

            ProviderUsageSectionView(
                provider: .codex,
                snapshot: model.codexSnapshot,
                message: model.codexMessage,
                statusLabel: nil,
                displayMode: limitDisplayMode,
                showsFiveHourUsage: showFiveHourUsage
            ) {
                VStack(spacing: 10) {
                    if let credits = model.codexSnapshot?.credits {
                        CardHeaderView(icon: "creditcard", title: "Credits",
                                       trailing: credits.unlimited ? "Unlimited" : credits.balance ?? (credits.hasCredits ? "Available" : "0"))
                            .statusSectionCard()
                    }
                    if let resetCredits = model.rateLimitResetCredits {
                        RateLimitResetCreditsCardView(summary: resetCredits)
                    }

                    if model.usageUnavailable {
                        Text(model.lastUsageUpdate.map { "Some local usage is missing. Last complete scan at \($0.formatted(date: .abbreviated, time: .shortened))." } ?? "Some local usage could not be read.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if model.lastUsageUpdate == nil {
                        ProgressView("Reading local usage…").controlSize(.small)
                    }
                    if model.lastUsageUpdate != nil || model.codexUsageSummary.isIncomplete {
                        DailyUsageCardView(days: model.codexUsageSummary.dailyUsage)

                        TokenUsageCardView(summary: model.codexUsageSummary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let message = updater.installError ?? updater.lastError {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message).foregroundStyle(.orange)
                    Link("Download the latest version", destination: UpdateChecker.releasesPage)
                }.font(.caption)
            }
            LastUpdatedCardView(text: lastUpdatedText, isRefreshing: model.isRefreshing)
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionView(title: "STARTUP") {
                SettingsToggleRowView(
                    icon: "power",
                    title: "Open at Login",
                    subtitle: "Open Codex Monitor when you log in",
                    isOn: $launchAtLogin.isEnabled
                )
            }

            SettingsSectionView(title: "MENU BAR") {
                SettingsMenuBarVersionRowView(
                    icon: "menubar.rectangle",
                    title: "Display",
                    subtitle: "Choose menu bar layout",
                    selection: $menuBarDisplayVersionRaw
                )

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsToggleRowView(
                    icon: "clock.arrow.circlepath",
                    title: "Reset Times",
                    subtitle: "Show reset countdowns in the menu bar",
                    isOn: $showMenuBarResetTimes
                )
            }

            SettingsSectionView(title: "DOCK") {
                SettingsToggleRowView(
                    icon: "dock.rectangle",
                    title: "Dock Icon",
                    subtitle: "Show Codex Monitor in the Dock",
                    isOn: $showDockIcon
                )

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsToggleRowView(
                    icon: "number.square",
                    title: "Values",
                    subtitle: "Show the 5h value on the Dock icon",
                    isOn: $showDockValues,
                    disabled: !showDockIcon || !showFiveHourUsage
                )
            }

            SettingsSectionView(title: "USAGE") {
                SettingsToggleRowView(
                    icon: "clock",
                    title: "5-Hour Usage",
                    subtitle: "Show in the panel, menu bar and Dock",
                    isOn: $showFiveHourUsage
                )

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsPickerRowView(
                    icon: "chart.bar.xaxis",
                    title: "Usage Logic",
                    subtitle: limitDisplayMode.description,
                    selection: $limitDisplayModeRaw
                )

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsUsagePreviewView(
                    snapshot: model.codexSnapshot,
                    displayMode: limitDisplayMode,
                    showsFiveHourUsage: showFiveHourUsage
                )
            }

            if let path = model.cliPath {
                SettingsInfoRowView(icon: "terminal", title: "Codex CLI", subtitle: path)
                    .help(path)
            }
            if let error = launchAtLogin.lastError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            SettingsAboutCardView(updater: updater)
        }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .font(.system(size: 13, weight: .bold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)

                Text("Codex Monitor")
                    .font(.system(size: 14, weight: .bold))
            }

            Spacer()

            Button {
                withAnimation(.snappy(duration: 0.24)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: showSettings ? "xmark.circle.fill" : "gearshape")
                    .font(.system(size: 14))
                    .foregroundStyle(showSettings ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .help(showSettings ? "Close Settings" : "Settings")
            .accessibilityLabel(showSettings ? "Close Settings" : "Settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                Task { await model.refresh() }
            } label: {
                HStack(spacing: 6) {
                    if model.isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 14)
                    }

                    Text(model.isRefreshing ? "Refreshing" : "Refresh")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(model.isRefreshing)
            .help(model.isRefreshing ? "Refreshing" : "Refresh")
            .accessibilityLabel("Refresh")

            Link("Dashboard", destination: URL(string: "https://chatgpt.com/codex/settings/usage")!)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .help("Open Codex usage in your browser")
            Spacer(minLength: 0)

            footerTrailingActions
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var footerTrailingActions: some View {
        HStack(spacing: 8) {
            if updater.updateAvailable, let latestVersion = updater.latestVersion {
                UpdateButton(version: latestVersion)
            } else {
                footerVersionStatus
            }

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("Quit")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.primary.opacity(0.06))
                    }
            }
            .buttonStyle(.plain)
        }
    }

    private var footerVersionStatus: some View {
        Button {
            Task { await updater.checkForUpdates(force: true) }
        } label: {
            HStack(spacing: 6) {
                if updater.isChecking {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                }

                Text(footerUpdateText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(footerUpdateColor)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(updater.isChecking)
        .fixedSize(horizontal: true, vertical: false)
        .help(updater.isChecking ? "Checking for Updates" : "Check for Updates")
        .accessibilityLabel("Check for Updates")
        .animation(.easeInOut(duration: 0.18), value: updater.isChecking)
        .animation(.easeInOut(duration: 0.18), value: updater.lastCheckCompletedAt)
        .onChange(of: updater.lastCheckCompletedAt) { _, _ in
            guard updater.isUpToDate else { showFooterUpToDate = false; return }
            Task {
                showFooterUpToDate = true
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                showFooterUpToDate = false
            }
        }
    }

    private var footerUpdateText: String {
        if updater.isChecking { return "Checking" }
        if updater.lastError != nil { return "Check failed" }
        if showFooterUpToDate && updater.isUpToDate { return "Up to date" }
        return "v\(appVersion)"
    }

    private var footerUpdateColor: Color {
        if updater.lastError != nil { return .red }
        if showFooterUpToDate && updater.isUpToDate { return .green }
        return .secondary
    }

    private var lastUpdatedText: String {
        guard let date = model.lastUpdated else { return "Waiting" }
        return "Limits updated \(date.formatted(date: .omitted, time: .shortened))"
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    private var limitDisplayMode: LimitDisplayMode {
        LimitDisplayMode(rawValue: limitDisplayModeRaw) ?? .remaining
    }

    private func notifyDockSettingsChanged() {
        NotificationCenter.default.post(name: .codexMonitorDockSettingsChanged, object: nil)
    }

}
