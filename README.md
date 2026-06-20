# Codex Usage Monitor

A lightweight macOS menu bar app for tracking Codex rate-limit usage, weekly usage, and banked reset credits.

![Codex Usage Monitor menu bar preview](assets/screenshots/codex-usage-monitor-menu.png)

## What It Shows

- Banked Codex reset credits
- Granted and expiry dates for reset credits
- 5-hour session usage remaining
- Weekly usage remaining
- Reset times for each usage window
- Last refreshed timestamps
- A tiny menu bar badge with your available reset count

## Why

Codex usage windows are easy to lose track of while you are working. Codex Usage Monitor keeps the useful numbers in one compact menu so you can quickly answer:

- How much of my current 5-hour window is left?
- How much weekly usage is left?
- When do those windows reset?
- Do I have any banked reset credits?

## Install From Source

Requirements:

- macOS 13 or newer
- Xcode Command Line Tools with `swiftc`
- A local Codex login at `~/.codex/auth.json`

Build and open the app:

```bash
git clone https://github.com/MrJim-Dev/codex-usage-monitor.git
cd codex-usage-monitor/macos-menu-bar
./scripts/build_app.sh
./scripts/open_app.sh
```

The built app appears at:

```text
macos-menu-bar/build/Codex Usage Monitor.app
```

## Run In The Background

Codex Usage Monitor is a menu bar app, so it can run quietly in the background after login.

Install the recommended Codex-triggered LaunchAgent:

```bash
cd codex-usage-monitor/macos-menu-bar
./scripts/install_launch_agent.sh
```

Default behavior:

- Starts after macOS login.
- Checks every 30 seconds.
- Opens Codex Usage Monitor when the Codex app is running.
- Avoids reopening the monitor when you are not using Codex.

If you want it to start at every login regardless of whether Codex is open:

```bash
./scripts/install_launch_agent.sh --mode always
```

Uninstall background launch:

```bash
./scripts/uninstall_launch_agent.sh
```

## How It Works

Codex Usage Monitor combines two data sources:

- Live banked reset credits from the Codex reset-credit endpoint.
- Local usage snapshots from recent `~/.codex/sessions/**/*.jsonl` files.

The app avoids scanning all session logs on every click. It caches the last known values, refreshes in the background, and only reads the tail of recent session files for usage snapshots.

## CLI Companion

The repo also includes a small Python CLI for inspecting banked reset credits:

```bash
python3 codex_usage_monitor.py
```

Raw JSON:

```bash
python3 codex_usage_monitor.py --json
```

## Privacy

Codex Usage Monitor runs locally. It reads:

- `~/.codex/auth.json` for the Codex access token
- `~/.codex/sessions/**/*.jsonl` for recent rate-limit snapshots

It does not store or upload your token. The only network request is the live reset-credit request to ChatGPT/Codex using your existing local Codex credentials.

## Caveats

This is an unofficial utility. It depends on local Codex files and an internal Codex/ChatGPT endpoint that may change without notice.

## Name

The app is named **Codex Usage Monitor** because it is broader than reset credits: it monitors Codex usage windows, weekly limits, reset times, and banked credits.

## License

MIT
