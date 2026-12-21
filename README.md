<div align="center">
  <img src="Resources/logobgfree.png" alt="OLoveBar icon" width="144" />
  <h1>OLoveBar</h1>
  <p>A customizable menu bar and interactive notch for macOS.</p>

  <img src="https://img.shields.io/badge/macOS-26%2B-555" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/Swift-6.2-F05138" alt="Swift 6.2" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL%20v3-blue" alt="GPL v3" /></a>
</div>

![OLoveBar desktop setup](Assets/unixprn.png)

## Features

- Liquid Glass interface built with SwiftUI and AppKit.
- AeroSpace workspace switching and live updates via its native socket.
- Interactive notch with media playback, system controls, application menus, and an upcoming agenda.
- Native widget menus for Wi-Fi, sound, calendar, notes, and system metrics.
- Local tasks with optional Notion synchronization and comments.
- CPU, memory, network, disk, and uptime monitoring.
- Independent display layouts, configurable widgets, and notification banner placement.

![Expanded notch](Assets/notch.png)

### Wi-Fi and sound controls

- **Wi-Fi** shows connection status and signal strength in the bar. Click it to turn Wi-Fi on or off, scan nearby networks, connect to known or new networks, and click the connected network to disconnect. Expand **Other Networks** and select **Join Other Network…** to enter a hidden network manually. Nearby Instant Hotspot devices can be joined from **Personal Hotspots** when macOS makes them available. Hold Option while opening the menu to view and copy connection details or open Wireless Diagnostics. Network names and scanning depend on Location Services. If access is unavailable, the menu offers a link to the relevant privacy settings.
- **Volume** lets you adjust the volume, mute or unmute, and select available output devices. Hold Option while opening the menu to select an input device. The volume slider is disabled for devices with fixed volume. The menu can also display battery levels reported by supported connected Bluetooth headphones when Bluetooth access is available. Noise Cancellation, Transparency, and Adaptive listening modes appear when the active output exposes these controls. To show the percentage in the bar, enable **Show Volume Percentage** under **Settings → Widgets → Options** on the desired display, then click **Save**.

Use the macOS Wi-Fi, Bluetooth, or Sound settings for Instant Hotspot, additional AirPods controls including Spatial Audio, and additional AirPlay destinations when they are unavailable in OLoveBar.

## Installation

Requires macOS 26 or later. [AeroSpace](https://github.com/nikitabobko/AeroSpace) 0.21+ is optional.

### Homebrew

```sh
brew tap SacrilegeWasTaken/tap
brew install --cask olovebar
```

### Nix

Add the flake input.

```nix
inputs.olovebar.url = "git+https://codeberg.org/sacrilegewastaken/olovebar.git";
```

Add the package to your nix-darwin configuration.

```nix
environment.systemPackages = [
  olovebar.packages.aarch64-darwin.default
];
```

## Configuration

Right-click the Apple logo or an empty area of the bar and select **Settings…**.
Configure appearance, widget visibility and ordering, notifications, and integrations.
Open settings on the display you want to customize.

Configuration and local notes are stored in `~/.config/olovebar/`.
Grant Accessibility, Calendar, and Location Services permissions as needed for the corresponding features.

### Notion

Create a database with the following properties.

| Property | Type |
| --- | --- |
| `Name` | Title |
| `Date` | Date |
| `Done` | Checkbox |
| `Notes` | Text |
| `Local ID` | Text |

Create a [Notion integration](https://developers.notion.com/guides/notion-api/quick-start) with access to the database and read, insert, and update permissions. Open **Settings → Integrations**, add the database using its data source ID and integration token, then enable synchronization. Enable comment permissions to synchronize comments.

## Build from source

Requires Swift 6.2+, the macOS 26 SDK, and `uv`.

```sh
make build
make bundle
```

The application bundle is generated at `.build/OLoveBar.app`. Run `make run-app` to build and launch it.

## License

[GNU General Public License v3.0](LICENSE)
