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
    @State private var usagePeriod: CodexUsagePeriod = .today
    @State private var headerHeight: CGFloat = 0
    @State private var dashboardContentHeight: CGFloat = 0
    @State private var settingsContentHeight: CGFloat = 0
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
        guard headerHeight > 0, contentHeight > 0 else { return }

        let preferredHeight = ceil(headerHeight + contentHeight + 1)
        guard abs(lastReportedHeight - preferredHeight) > 0.5 else { return }

        lastReportedHeight = preferredHeight
        onPreferredHeightChange(preferredHeight)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProviderUsageSectionView(
                snapshot: model.codexSnapshot,
                message: model.codexMessage,
                displayMode: limitDisplayMode,
                showsFiveHourUsage: showFiveHourUsage
            ) {
                VStack(spacing: 10) {
                    if model.codexSnapshot?.credits != nil || model.rateLimitResetCredits != nil {
                        UsageCreditCardsView(credits: model.codexSnapshot?.credits, resets: model.rateLimitResetCredits)
                    }

                    if model.usageUnavailable {
                        Text(model.lastUsageUpdate.map { "Some local usage is missing. Last complete scan at \($0.formatted(date: .abbreviated, time: .shortened))." } ?? "Some local usage could not be read.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if model.lastUsageUpdate == nil {
                        Text("Reading local usage…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if model.lastUsageUpdate != nil || model.codexUsageSummary.isIncomplete {
                        TokenUsageCardView(summary: model.codexUsageSummary, period: $usagePeriod)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionView(title: "GENERAL") {
                SettingsToggleRowView(
                    icon: "power",
                    title: "Open at login",
                    isOn: $launchAtLogin.isEnabled
                )

                if let error = launchAtLogin.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsToggleRowView(
                    icon: "dock.rectangle",
                    title: "Show Dock icon",
                    isOn: $showDockIcon
                )

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsToggleRowView(
                    icon: "number.square",
                    title: "Show 5-hour value",
                    isOn: $showDockValues,
                    disabled: !showDockIcon || !showFiveHourUsage
                )
                .help("Requires the Dock icon and 5-hour usage")
            }

            SettingsSectionView(title: "MENU BAR") {
                SettingsPickerRowView(
                    icon: "menubar.rectangle",
                    title: "Menu bar layout",
                    selection: $menuBarDisplayVersionRaw
                ) {
                    ForEach(MenuBarDisplayVersion.allCases) { version in
                        Text(version.title).tag(version.rawValue)
                    }
                }
                .help("Full adds labels for each quota window")

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsToggleRowView(
                    icon: "clock.arrow.circlepath",
                    title: "Show reset countdowns",
                    isOn: $showMenuBarResetTimes
                )
            }

            SettingsSectionView(title: "USAGE") {
                SettingsToggleRowView(
                    icon: "clock",
                    title: "Show 5-hour usage",
                    isOn: $showFiveHourUsage
                )
                .help("Shows 5-hour usage in the panel, menu bar, and Dock")

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                SettingsPickerRowView(
                    icon: "chart.bar.xaxis",
                    title: "Show quota as",
                    selection: $limitDisplayModeRaw
                ) {
                    ForEach(LimitDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 5)

                Link(destination: URL(string: "https://chatgpt.com/codex/settings/usage")!) {
                    HStack(spacing: 9) {
                        Image(systemName: "arrow.up.right.square")
                            .frame(width: 20)
                            .foregroundStyle(PanelIconStyle.foreground)
                            .accessibilityHidden(true)

                        Text("View Codex usage")

                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .help("Open Codex usage in your browser")
            }

            SettingsAboutCardView(updater: updater, cliPath: model.cliPath)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                ProviderIconView(provider: .codex, size: 15)
                    .foregroundStyle(PanelIconStyle.foreground)
                    .accessibilityHidden(true)

                Text("Codex Monitor")
                    .font(.system(size: 14, weight: .bold))
            }
            .fixedSize()

            Spacer(minLength: 0)

            if !showSettings {
                refreshStatus
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                refreshButton
            }

            Button {
                withAnimation(.snappy(duration: 0.24)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: showSettings ? "xmark.circle.fill" : "gearshape")
                    .font(.system(size: 14))
                    .foregroundStyle(PanelIconStyle.foreground)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showSettings ? "Close Settings" : "Settings")
            .accessibilityLabel(showSettings ? "Close Settings" : "Settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var refreshStatus: some View {
        if model.isRefreshing {
            Text("Refreshing…")
        } else if model.codexSnapshot != nil, let lastUpdated = model.lastUpdated {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if context.date.timeIntervalSince(lastUpdated) < 60 {
                    Text("Updated just now")
                } else {
                    Text("Updated \(lastUpdated.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))")
                }
            }
            .help(lastUpdated.formatted(date: .abbreviated, time: .shortened))
        } else {
            Text(model.codexMessage == nil ? "Waiting for limits" : "Limits unavailable")
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await model.refresh() }
        } label: {
            Group {
                if model.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PanelIconStyle.foreground)
                }
            }
            .frame(width: 26, height: 24)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(model.isRefreshing)
        .help("Refresh Codex usage")
        .accessibilityLabel("Refresh Codex usage")
    }

    private var limitDisplayMode: LimitDisplayMode {
        LimitDisplayMode(rawValue: limitDisplayModeRaw) ?? .remaining
    }

    private func notifyDockSettingsChanged() {
        NotificationCenter.default.post(name: .codexMonitorDockSettingsChanged, object: nil)
    }

}
