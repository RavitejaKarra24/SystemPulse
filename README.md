# SystemPulse

A native macOS menu-bar utility for live **CPU, memory, network, disk, battery, and process** monitoring — no Dock icon, zero telemetry.

## Live preview

| Overview (Nightshift) | All 5 Districts |
| :---: | :---: |
| ![Live Nightshift overview dashboard](docs/screenshots/nightshift.gif) | ![Animated CPU, Memory, Network, Disk, and Power districts](docs/screenshots/districts.gif) |

## Screenshots

| Overview | CPU | Memory |
| :---: | :---: | :---: |
| ![Overview](docs/screenshots/overview-dark.png) | ![CPU](docs/screenshots/cpu-dark.png) | ![Memory](docs/screenshots/memory-dark.png) |

| Network | Disk | Power |
| :---: | :---: | :---: |
| ![Network](docs/screenshots/network-dark.png) | ![Disk](docs/screenshots/disk-dark.png) | ![Power](docs/screenshots/power-dark.png) |

<details>
<summary><strong>Light appearance screenshots</strong></summary>

| Overview | CPU | Memory |
| :---: | :---: | :---: |
| ![Overview Light](docs/screenshots/overview-light.png) | ![CPU Light](docs/screenshots/cpu-light.png) | ![Memory Light](docs/screenshots/memory-light.png) |

| Network | Disk | Power |
| :---: | :---: | :---: |
| ![Network Light](docs/screenshots/network-light.png) | ![Disk Light](docs/screenshots/disk-light.png) | ![Power Light](docs/screenshots/power-light.png) |

</details>

> Animations use live telemetry samples, pause when the panel closes, and respect macOS Reduce Motion. SystemPulse lives exclusively in your **menu bar** (no Dock icon); click its live gauge to open the panel, or launch with `open ~/Applications/SystemPulse.app --args --show-panel`.

## Install

Requires **macOS 14.0+**, Xcode Command Line Tools, and Git.

```bash
xcode-select --install  # only if `swift --version` fails
git clone https://github.com/RavitejaKarra24/SystemPulse.git
cd SystemPulse
./install.sh
```

`install.sh` builds a release binary, ad-hoc signs a `.app`, installs it to `~/Applications/SystemPulse.app`, cleans up `dist/`, and launches the app (no `sudo`).

<details>
<summary>Optional prebuilt ZIP, updating, and uninstalling</summary>

### Optional: prebuilt zip

If you cannot build from source, [download SystemPulse.zip](https://github.com/RavitejaKarra24/SystemPulse/raw/main/SystemPulse.zip)
(~2.2 MB, Apple Silicon/arm64; note that the prebuilt ZIP may lag behind source previews). Intel users should build from source. Unzip it and move `SystemPulse.app` into **Applications**.
The app is ad-hoc signed, not notarized; downloaded/quarantined copies can be blocked by Gatekeeper. If macOS offers it, review **System Settings > Privacy & Security > Security > Open Anyway** before deciding whether to allow it. Building with `./install.sh` is the supported path.

### Launch, update, and uninstall

```bash
# Launch
open "$HOME/Applications/SystemPulse.app"

# Update from the cloned project
git pull --ff-only
./install.sh

# Uninstall: choose Quit SystemPulse normally first and wait for cleanup to finish.
# Then move ~/Applications/SystemPulse.app to Trash in Finder.
```

</details>

## Features

| Area | What it shows |
|---|---|
| Menu bar | Choose/reorder CPU, memory, network, home-volume disk and battery; gauges, compact, detailed or icon-only styles |
| Overview | Live CPU, memory, network, storage and power summaries; jump into any topic |
| CPU | Timestamped 5m/1h/24h history, per-core use, local 30-day per-app CPU history (pauseable, clearable, CSV export), and top processes |
| Memory | Usage breakdown, swap used, estimated pressure, and biggest consumers |
| Network | Aggregate or selected-interface rates/session totals, local IPv4/IPv6 and link status |
| Disk | Mounted-volume capacity, all-device I/O history, read-only folder explorer and reviewed home-cache cleanup queue |
| Power | Charge, estimates, battery details, Low Power Mode, charging explanations and collection-source/limit disclosure |
| Processes | Search by name, PID, bundle or path; show all groups; confirmed force quit with system/self protection |
| Alerts & Insights | Opt-in local notifications (CPU, memory headroom, disk, battery, thermal) and measurement-based read-only insights |
| Diagnostics | User-confirmed local JSON/CSV export with raw units and timestamped history; no private identifiers |

## Privacy

SystemPulse reads counters and local interface/volume metadata on your Mac. **Nothing is uploaded or sent to any service.** There are no public-IP lookups, SSID queries, or Location Services requests.

- **In-memory chart history** (CPU, memory, network, disk I/O, power) stays in memory for the current session only.
- **Local 30-day CPU usage history** (toggleable in **Settings → General** or the CPU tab) stores bounded hourly per-app/per-process CPU totals locally at `~/Library/Application Support/SystemPulse/CPU Usage/` and can be paused, exported to CSV, or cleared anytime.
- **Diagnostics export** writes locally only after you choose a destination and excludes process names, paths, volume names/IDs, addresses, and device identifiers.
- **Local notifications** are off by default and contain only aggregate measurements.

---

<details>
<summary><strong>Usage guide & keyboard shortcuts</strong></summary>

- **Click** the menu bar icon to open the panel; click anywhere else to close it. Right-click for quick style/rate/network/login controls and Quit.
- **Keyboard shortcuts:** `0` returns to Overview; `1`–`5` switch between enabled CPU, Memory, Network, Disk, and Power modules; `⌘⇧C` copies a text snapshot; `⌘F` focuses search on CPU/Memory; `⌘,` opens Settings; `Esc` clears chart inspection or navigates back.
- **Inspect charts:** choose **5m, 1h, or 24h**, hover for timestamps, or focus a chart and use **←/→**. **Pause** freezes only that chart while sampling continues.
- **Export diagnostics:** click the share icon, choose JSON or CSV, and pick a local save location.
- **Network & volume selection:** pick a specific interface on Network or a mounted volume on Disk; Overview, menu bar, and exports keep aggregate network and home-volume values.
- **Disk cleanup & folder explorer:** Disk scans target well-known home cache locations; reviewed cleanup queues up to 50 items and moves to Trash only after explicit review and confirmation. **Choose Folder…** runs a separate read-only inventory with Space/Quick Look previews.
- **Hardware sources & limits:** expand the disclosure on Power to distinguish public APIs from optional battery-registry details. GPU/fan/extra sensor telemetry and accessory batteries are not collected.
- **Alerts:** explicitly enable alerts in Settings and authorize notifications. Each rule enforces a threshold, sustained duration (≥30s), cooldown (≥15m), and recovery before re-alerting.

</details>

<details>
<summary><strong>Troubleshooting</strong></summary>

- **Can't find the app after opening it:** It has no Dock icon by design. Look in the menu bar at the top right of the screen (if full, temporarily hide or quit another menu-bar item).
- **Disk scan seems slow:** It walks common cache folders in the background while the rest of the app stays responsive. Cancel stops cooperatively; partial/stopped scans are read-only and cannot authorize cleanup.
- **Numbers freeze or look stale:** Right-click the menu bar icon, choose Quit, and reopen with `open "$HOME/Applications/SystemPulse.app"`.
- **Prebuilt zip blocked by macOS:** That is Gatekeeper for ad-hoc signed downloads. Use **Open Anyway** in System Settings > Privacy & Security, or build locally with `./install.sh`.

</details>

<details>
<summary><strong>Release status & roadmap</strong></summary>

[Phased plan and feature statuses](ROADMAP.md) · [Design direction](DESIGN.md) · [Validation and remaining checks](docs/VALIDATION.md) · [Hardware/API scope](docs/HARDWARE_FEASIBILITY.md) · [Resource hardening](docs/LONG_SESSION_HARDENING.md) · [Current release validation](docs/RELEASE_VALIDATION_2026-10-09.md) · [Release gates](docs/RELEASE_CHECKLIST.md) · [Artifact verification](docs/ARTIFACT_VERIFICATION.md) · [Earlier interface walkthrough](organized%20view.webm)

The Nightshift preview updates the dashboard and district views with animated pixel-art scenes driven by live telemetry samples (CPU cores, RAM grid, network lanes, disk I/O, and power state).

The previous packaged candidate was **1.7.2 (build 18)** ([implementation & validation results](docs/TODO_IMPLEMENTATION_2026-10-09.md)). Remaining roadmap items and release gates are tracked in [todo.md](todo.md) and [ROADMAP.md](ROADMAP.md).

</details>

<details>
<summary><strong>For developers (commands, distribution model, layout, architecture & limitations)</strong></summary>

### Everyday commands

```bash
make run                 # Run from SwiftPM during development
make build               # Assemble dist/SystemPulse.app and install it to ~/Applications
make test                # Build, install, and validate both copies
make unit-test           # Deterministic telemetry/action/search and appearance-render tests
make check               # Unit tests and warnings-as-errors debug build
make lint                # Swift formatting/style checks
make format              # Apply the standard Swift formatter
make measure-performance # Opt-in release CPU/footprint/wakeup probes (~6 min), no permissions
make bundle              # Same as make build
make zip                 # Build, install, archive, unpack, and re-verify SystemPulse.zip
make verify-zip          # Check the committed zip unpacks, verifies, and isn't stale
make install             # Build, install to ~/Applications, and launch
make clean               # Remove .build and dist (does not uninstall ~/Applications)
```

Every invocation of `scripts/build-app.sh` updates `~/Applications/SystemPulse.app` unless `SKIP_LOCAL_INSTALL=1` is set. Run `make install-safety-test` for isolated installer refusal regressions.

If Command Line Tools reports a missing `SwiftUIMacros` plugin, run with full Xcode:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check
```

Generate deterministic UI previews (simulated readings) with:

```bash
SYSTEMPULSE_SCREENSHOT_DIR=/tmp/systempulse-previews make unit-test
```

### Distribution model

SystemPulse is **source-distributed**. The supported install path is `./install.sh` to `~/Applications`. The app is ad-hoc signed, not notarized.

- Use the same bundle identifier (`local.systempulse.monitor`) and install path (`~/Applications/SystemPulse.app`) on every build.
- Regenerate `SystemPulse.zip` with `make zip` (using `ditto -c -k --keepParent`, never `zip`) and bump `CFBundleShortVersionString` in `Resources/Info.plist` when publishing a new downloadable build.

### Performance probes

See [docs/PERFORMANCE.md](docs/PERFORMANCE.md) for probe method, scope, and current measurements.

### Layout

| Path | Responsibility |
|---|---|
| `Sources/SystemPulse/AppDelegate.swift` | App lifecycle, status item, popover, menu-bar ownership |
| `Sources/SystemPulse/MonitorStore.swift` | `@MainActor` UI state, bounded histories, user actions, toasts |
| `Sources/SystemPulse/SystemSampler.swift` | Mach/BSD CPU, memory, filesystem, network, load, uptime, thermal sampling |
| `Sources/SystemPulse/PowerSampler.swift` | Battery, adapter, and system power draw sampling |
| `Sources/SystemPulse/MetricHistory.swift` | Bounded timestamped raw and aggregate history |
| `Sources/SystemPulse/NetworkInterfaces.swift` | Local interface metadata and independent rate tracking |
| `Sources/SystemPulse/VolumeMonitoring.swift` | Mounted-volume metadata and safe selection fallback |
| `Sources/SystemPulse/DiagnosticsExport.swift` | Privacy-allowlisted JSON/CSV schema and atomic saves |
| `Sources/SystemPulse/AlertEngine.swift` / `AlertCoordinator.swift` | Pure sustained rules, recovery/cooldown and per-source timestamps |
| `Sources/SystemPulse/Preferences.swift` / `SettingsWindowController.swift` | Persisted/migrated preferences and retained native Settings window |
| `Sources/SystemPulse/DiskScanner.swift` / `DiskScanScope.swift` | Cancellable home cleanup and read-only folder inventory |
| `Sources/SystemPulse/CleanupQueue.swift` / `CleanupReviewWindowController.swift` | Session-only cleanup queue and reviewed Trash execution |
| `Sources/SystemPulse/FolderInventory.swift` / `Views/FolderInventoryCard.swift` | Bounded folder explorer and scope-validated Quick Look |
| `Sources/SystemPulse/Art/` | Nightshift & district pixel-art assets |
| `Sources/SystemPulse/Views/` | SwiftUI presentation, Nightshift hero, and district animations |
| `Resources/Info.plist` | Bundle metadata, `LSUIElement`, version strings |
| `scripts/` | Build, install, zip packaging, verification, and performance scripts |
| `install.sh` | One-command user-local installation and launch |

### Architecture notes

Sampling runs off the main actor; `MonitorStore` owns observable state on `@MainActor`. Counter history continues with the panel closed while process/power/volume polling throttles down. Workspace sleep/wake suspends polling and refreshes counter baselines without clearing history.

### Limitations

- Per-process network throughput is not available via public macOS APIs without elevated privileges.
- Disk cleanup targets well-known developer/cache locations; folder inventory is read-only.
- Launch at Login (`SMAppService`) may be rejected by macOS for an ad-hoc-signed build.
- GPU/fan/extra sensor telemetry and accessory batteries are not collected.
- Memory pressure is estimated from available headroom rather than the private OS pressure signal.

</details>
