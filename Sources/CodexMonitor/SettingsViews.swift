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

struct SettingsPickerRowView<Options: View>: View {
    let icon: String
    let title: String
    @Binding var selection: String
    @ViewBuilder let options: () -> Options
    private let pickerWidth: CGFloat = 176

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PanelIconStyle.foreground)
                .frame(width: 20)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 12, weight: .semibold))

            Spacer(minLength: 8)

            Picker(title, selection: $selection, content: options)
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.regular)
                .frame(width: pickerWidth, height: 28, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct SettingsToggleRowView: View {
    let icon: String
    let title: String
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PanelIconStyle.foreground)
                .frame(width: 20)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(disabled ? .tertiary : .primary)

            Spacer(minLength: 8)

            Toggle(title, isOn: $isOn)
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
                .foregroundStyle(PanelIconStyle.foreground)
                .frame(width: 20)
                .accessibilityHidden(true)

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
    let cliPath: String?
    @State private var showsDiagnostics = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionView(title: "ABOUT") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Version \(updater.currentVersion)")
                            .font(.system(size: 12, weight: .semibold))

                        Spacer(minLength: 8)

                        if !updater.isChecking, updater.updateAvailable, let latestVersion = updater.latestVersion {
                            UpdateButton(version: latestVersion)
                        } else {
                            updateCheckButton
                        }
                    }

                    updateErrorDetails

                    Divider().opacity(0.35)

                    githubLink

                    Divider().opacity(0.35)

                    diagnostics
                }
            }

            quitButton
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var githubLink: some View {
        Link(destination: UpdateChecker.repositoryPage) {
            HStack {
                Text("Star on GitHub")
                    .font(.system(size: 12, weight: .semibold))

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(PanelIconStyle.foreground)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .help("Open the Codex Monitor repository in your browser")
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                showsDiagnostics.toggle()
            } label: {
                HStack {
                    Text("Diagnostics")
                        .font(.system(size: 12, weight: .semibold))

                    Spacer(minLength: 8)

                    Image(systemName: showsDiagnostics ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PanelIconStyle.foreground)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsDiagnostics ? "Expanded" : "Collapsed")

            if showsDiagnostics {
                SettingsInfoRowView(
                    icon: "terminal",
                    title: "Codex CLI path",
                    subtitle: cliPath ?? "Unavailable"
                )
                .help(cliPath ?? "Codex CLI path unavailable")

                Text("Codex Monitor uses the CLI to read account limits.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 29)
            }
        }
    }

    private var quitButton: some View {
        Button {
            NSApplication.shared.terminate(nil)
        } label: {
            Image(systemName: "power")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PanelIconStyle.foreground)
                .frame(width: 26, height: 24)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .help("Quit Codex Monitor")
        .accessibilityLabel("Quit Codex Monitor")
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
                        .foregroundStyle(PanelIconStyle.foreground)
                        .accessibilityHidden(true)
                }

                Text(updateCheckButtonTitle)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(updateCheckButtonForeground)
            .frame(width: 114, height: 24)
            .background {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(updater.isChecking ? 0.035 : 0.06))
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .disabled(updater.isChecking)
        .help(updater.isChecking ? "Checking for Updates" : "Check for Updates")
        .animation(.easeInOut(duration: 0.18), value: updater.isChecking)
        .animation(.easeInOut(duration: 0.18), value: updater.lastCheckCompletedAt)
    }

    private var updateCheckButtonTitle: String {
        if updater.isChecking { return "Checking…" }
        if updater.lastError != nil { return "Failed" }
        if updater.isUpToDate && updater.lastCheckCompletedAt != nil { return "Up to date" }
        return "Check for updates"
    }

    private var updateCheckButtonForeground: Color {
        if updater.isChecking { return .white }
        if updater.lastError != nil { return .red }
        if updater.isUpToDate && updater.lastCheckCompletedAt != nil { return .green }
        return .secondary
    }

    @ViewBuilder
    private var updateErrorDetails: some View {
        if !updater.isChecking, let error = updater.installError ?? updater.lastError {
            Text(error).font(.caption).foregroundStyle(.red)
            Link("Download manually", destination: UpdateChecker.releasesPage).font(.caption)
        }
    }
}
