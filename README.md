# Codex Monitor

<p align="center">
  <img src="https://codex-monitor.burakerenoglu.com/apps/codex-monitor/icon-rounded-20261030.webp" alt="Codex Monitor" width="340">
</p>

**Lightweight macOS menu bar Codex usage monitor.** Check your weekly limit and reset time in the menu bar. Turn on the five-hour window in Settings if your plan includes it.

<p align="center">
  <a href="https://github.com/burakereno/codex-monitor/releases/latest/download/CodexMonitor.dmg">
    <img src="https://img.shields.io/badge/Download-CodexMonitor.dmg-22c55e?style=for-the-badge&logo=apple&logoColor=white&cb=2" alt="Download CodexMonitor.dmg" height="48">
  </a>
  &nbsp;
  <a href="https://github.com/burakereno/codex-monitor/releases/latest">
    <img src="https://img.shields.io/github/v/release/burakereno/codex-monitor?style=for-the-badge&label=Latest&color=2563eb&cb=2" alt="Latest release" height="48">
  </a>
</p>

<p align="center">
  <sub>macOS 14.0+ · local Codex state only · Developer ID signed and notarized</sub>
</p>

<p align="center">
  <img src="docs/screenshot-main.png" alt="Codex Monitor usage popover" width="390">
  <img src="docs/screenshot-settings.png" alt="Codex Monitor settings popover" width="390">
</p>

<p align="center"><sub>Screenshots from an earlier release</sub></p>

## Features

- **Quota cards** — see weekly and optional 5-hour quota percentages with reset countdowns. Choose remaining or used quota in Settings.
- **Credits and resets** — see the credit balance and available limit resets side by side. Reset expiry dates show their exact times on hover.
- **Token usage on this Mac** — compare Today, Last 15 days, and This month using total, input, cached input, and output counts, daily trends, and usage by model.
- **View Codex usage** — open the Codex usage page from the Usage section in Settings.
- **Menu bar display modes** — choose Compact or Full. When both quotas are visible, a vertical bar separates them.
- **Dock controls** — optionally show the Dock icon and 5-hour value badge
- **Refresh** — manually refresh local Codex usage state
- **One-click in-app updates** — check for updates in Settings → About, then install the latest release when available.
- **Account limits** — Codex Monitor asks `codex app-server --listen stdio://` for limits. It never starts tasks or sends prompts to a model.
- **Native macOS** — SwiftUI + AppKit, runs as a menu bar app

### How the numbers work

Limits and credits follow the signed-in Codex account. Use **View Codex usage** in Settings to check your account usage in the browser.

Local token totals include sessions from all accounts that use the same `~/.codex/sessions` folder. **Today** starts at local midnight, **Last 15 days** includes today and the previous 14 days, and **This month** starts on the first day of the current month. The token counts, model breakdown, and daily trends use the selected period. Cached input is part of input. The three most-used models are listed individually, and any remaining models are grouped under **Other**.

Codex Monitor reads these files on your Mac and keeps the index in memory. An incomplete scan shows a warning.

If an older version fails to install an update, download the [latest DMG](../../releases/latest/download/CodexMonitor.dmg), quit Codex Monitor, and replace it in Applications.

## Installation

### Download DMG

1. Go to the [Releases](../../releases/latest) page
2. Download **`CodexMonitor.dmg`**
3. Open the DMG and drag **Codex Monitor.app** to your **Applications** folder

Double-click Codex Monitor to launch it. The app is Developer ID signed and notarized, and appears in your menu bar as **Codex Monitor**.

## Build from Source

### Requirements

- macOS 14.0+
- Xcode 16.0+
- Codex installed and logged in locally

### Steps

```bash
git clone https://github.com/burakereno/codex-monitor.git
cd codex-monitor

./scripts/build-app.sh
open ".build/Codex Monitor.app"
```

To run the tests with the same concurrency checks as CI, use:

```bash
swift test -Xswiftc -strict-concurrency=complete
```

## Tech Stack

- **SwiftUI** — popover UI
- **AppKit** — NSStatusItem, NSPopover, app lifecycle
- **Swift Package Manager** — build system
- **Codex app server** — local rate-limit state via stdio
