import AppKit
import SwiftUI

struct SettingsSectionView<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .tracking(0.4)

            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .statJackCardBackground()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsPickerRowView: View {
    let icon: String
    let title: String
    let subtitle: String
    @Binding var selection: String
    private let pickerWidth: CGFloat = 136

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))

                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 8)

            Picker("", selection: $selection) {
                ForEach(LimitDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()
            .frame(width: pickerWidth, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct SettingsMenuBarVersionRowView: View {
    let icon: String
    let title: String
    let subtitle: String
    @Binding var selection: String
    private let pickerWidth: CGFloat = 136

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))

                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 8)

            Picker("", selection: $selection) {
                ForEach(MenuBarDisplayVersion.allCases) { version in
                    Text(version.title).tag(version.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()
            .frame(width: pickerWidth, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct SettingsToggleRowView: View {
    let icon: String
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(disabled ? .tertiary : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(disabled ? .tertiary : .primary)

                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(disabled)
        }
        .padding(.vertical, 3)
    }
}

struct SettingsInfoRowView: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }
}

struct SettingsAboutCardView: View {
    @ObservedObject var updater: UpdateChecker
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("ABOUT")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(headerForeground)
                    .tracking(0.5)

                Spacer(minLength: 8)

                updateCheckButton
            }

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Codex Monitor")
                            .font(.system(size: 13, weight: .bold))

                        Text("Version \(updater.currentVersion)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    Text("Lightweight Codex usage monitor for macOS")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    updateStatusText
                }

                Spacer(minLength: 8)

                if updater.updateAvailable, let latestVersion = updater.latestVersion {
                    UpdateButton(version: latestVersion)
                }
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(cardFill)
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(cardHighlight, lineWidth: 0.5)
                }
                .shadow(color: cardShadow, radius: 8, y: 2)
        }
    }

    private var updateCheckButton: some View {
        Button {
            Task { await updater.checkForUpdates(force: true) }
        } label: {
            HStack(spacing: 4) {
                if updater.isChecking {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9, weight: .semibold))
                }

                Text(updateCheckButtonTitle)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(updateCheckButtonForeground)
            .frame(width: 86, height: 24)
            .background {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(updater.isChecking ? 0.035 : 0.06))
            }
        }
        .buttonStyle(.plain)
        .frame(width: 86, height: 24)
        .contentShape(Rectangle())
        .disabled(updater.isChecking)
        .help(updater.isChecking ? "Checking for Updates" : "Check for Updates")
        .animation(.easeInOut(duration: 0.18), value: updater.isChecking)
        .animation(.easeInOut(duration: 0.18), value: updater.lastCheckCompletedAt)
    }

    private var updateCheckButtonTitle: String {
        if updater.isChecking { return "Checking" }
        if updater.lastError != nil { return "Failed" }
        if updater.isUpToDate && updater.lastCheckCompletedAt != nil { return "Up to date" }
        return "Check"
    }

    private var updateCheckButtonForeground: Color {
        if updater.isChecking { return Color(nsColor: .tertiaryLabelColor) }
        if updater.lastError != nil { return .red }
        if updater.isUpToDate && updater.lastCheckCompletedAt != nil { return .green }
        return .secondary
    }

    @ViewBuilder
    private var updateStatusText: some View {
        if updater.isChecking {
            Text("Checking for updates...")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        } else if let error = updater.installError ?? updater.lastError {
            Text(error).font(.caption).foregroundStyle(.red)
            Link("Download manually", destination: UpdateChecker.releasesPage).font(.caption)
        } else if updater.updateAvailable, let latestVersion = updater.latestVersion {
            Text("Version \(latestVersion) available")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
        } else if updater.isUpToDate && updater.lastCheckCompletedAt != nil {
            Text("Up to date")
                .font(.system(size: 10))
                .foregroundStyle(.green)
        }
    }

    private var cardFill: Color {
        if colorScheme == .dark {
            return Color.black.opacity(0.30)
        }
        return Color.black.opacity(0.03)
    }

    private var cardHighlight: Color {
        if colorScheme == .dark {
            return Color.white.opacity(0.07)
        }
        return Color.black.opacity(0.045)
    }

    private var cardShadow: Color {
        colorScheme == .dark ? Color.black.opacity(0.32) : Color.black.opacity(0.065)
    }

    private var headerForeground: Color {
        if colorScheme == .dark {
            return Color(nsColor: .secondaryLabelColor)
        }
        return Color(nsColor: .tertiaryLabelColor)
    }
}

struct SettingsUsagePreviewView: View {
    let snapshot: RateLimitsSnapshot?
    let displayMode: LimitDisplayMode
    let showsFiveHourUsage: Bool

    var body: some View {
        VStack(spacing: 7) {
            if showsFiveHourUsage {
                previewRow(title: snapshot?.primary?.shortLabel ?? "5h", window: snapshot?.primary, segmented: false)
            }
            previewRow(title: snapshot?.secondary?.shortLabel ?? "W", window: snapshot?.secondary,
                       segmented: snapshot?.secondary?.windowDurationMins == 10_080)
        }
        .padding(.vertical, 2)
    }

    private func previewRow(title: String, window: RateLimitWindow?, segmented: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .leading)

            if segmented {
                SegmentedUsageBarView(value: displayMode.barValue(for: window), tint: displayMode.tint(for: window))
            } else {
                UsageBarView(value: displayMode.barValue(for: window), tint: displayMode.tint(for: window))
            }

            Text(displayMode.percent(for: window).map { "\($0)%" } ?? "--")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}
