# Codex Usage Monitor macOS App

Native macOS menu bar app source for Codex Usage Monitor.

## Build

```bash
./scripts/build_app.sh
```

## Run

```bash
./scripts/open_app.sh
```

The app bundle is generated at:

```text
build/Codex Usage Monitor.app
```

## Background Launch

Start the app automatically when Codex is running:

```bash
./scripts/install_launch_agent.sh
```

Start the app at every login:

```bash
./scripts/install_launch_agent.sh --mode always
```

Remove the LaunchAgent:

```bash
./scripts/uninstall_launch_agent.sh
```
