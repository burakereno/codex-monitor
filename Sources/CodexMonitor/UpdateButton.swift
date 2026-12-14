import AppKit
import SwiftUI

struct UpdateButton: View {
    let version: String
    @ObservedObject private var updater = UpdateChecker.shared

    var body: some View {
        Button {
            updater.downloadAndInstall()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: updater.isDownloading ? "arrow.down.circle" : "arrow.down.circle.fill")
                    .accessibilityHidden(true)

                Text(updater.isDownloading ? "\(Int(updater.downloadProgress * 100))%" : "Update \(version)")
                    .fontDesign(updater.isDownloading ? .monospaced : .default)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.green)
            }
        }
        .buttonStyle(.plain)
        .disabled(updater.isDownloading)
        .onHover { hovering in
            if hovering { NSCursor.pointingHand.push() }
            else { NSCursor.pop() }
        }
        .help(updater.isDownloading ? "Downloading update" : "Download Codex Monitor \(version)")
    }
}
