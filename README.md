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

### Application menus

Click the **Current App** widget to open a native dropdown of the active application's menus, with cascading File, Edit, View, and other submenus. The expanded notch provides a horizontal menu strip beginning with the active application's own menu. Click a notch heading to open its menu, or move the pointer to another heading during tracking to switch menus. Scroll horizontally when the notch strip does not fit the available space. Use **Search Menus** in the Help menu to find commands.

To read and run application menu commands, grant access to OLoveBar in **System Settings → Privacy & Security**. The setting is named:

- **Accessibility** on macOS 26.
- **Device Control and Data Access** on macOS 27.0–27.2.
- **System & App Protection Override** on macOS 27.3 and later. Choose the individual applications you want OLoveBar to control, and allow access to those applications.

Menu contents refresh on demand, including dynamic entries, shortcuts, enabled states, and checkmarks. Standard command icons use native AppKit imagery where available. Application-specific artwork and formatting depend on what the source application's accessibility interface exposes.

### Wi-Fi and sound controls

- **Wi-Fi** shows connection status and signal strength in the bar. Click it to turn Wi-Fi on or off, scan nearby networks, connect to known or new networks, and click the connected network to disconnect. Expand **Other Networks** and select **Join Other Network…** to enter a hidden network manually. Nearby Instant Hotspot devices can be joined from **Personal Hotspots** when macOS makes them available. Hold Option while opening the menu to view and copy connection details or open Wireless Diagnostics. Network names and scanning depend on Location Services. If access is unavailable, the menu offers a link to the relevant privacy settings.
- **Volume** lets you adjust the volume, mute or unmute, and select available output devices, with built-in outputs listed first. Hold Option while opening the menu to select an input device. The volume slider is disabled for devices with fixed volume. Supported connected Bluetooth headphones show their reported charge next to the active output when Bluetooth access is available. Expand or collapse the active headset's controls to access available Noise Cancellation, Transparency, and Adaptive listening modes, confirmed Spatial Audio availability, Conversation Awareness where supported, and its settings. To show the percentage in the bar, enable **Show Volume Percentage** under **Settings → Widgets → Options** on the desired display, then click **Save**.

Conversation Awareness uses an isolated bundled helper for the private AVRouting system-audio context. Its companion library interposes one local entitlement check inside that helper process only. The helper validates the active route and confirms requested changes through system readback. The main application retains its normal process environment and permissions. If the private capability is unavailable, the device settings remain accessible.

Use the macOS Wi-Fi, Bluetooth, or Sound settings for Instant Hotspot, additional AirPods controls including Spatial Audio, and additional AirPlay destinations when they are unavailable in OLoveBar.

## Installation

Requires an Apple silicon Mac running macOS 26.0 or later. [AeroSpace](https://github.com/nikitabobko/AeroSpace) 0.21+ is optional.

OLoveBar's mandatory compatibility policy covers every macOS release from
26.0 onward. Changes must preserve the minimum deployment target and support
builds with the macOS 26 SDK and current SDK. Optional features that depend on
a newer system service or particular hardware must degrade gracefully when
unavailable. The project validates the oldest supported SDK, the current SDK,
and available macOS runtimes, and reports any versions that could not be tested.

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
Grant control access using the version-specific privacy setting above, and Calendar and Location Services access as needed for the corresponding features.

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

Requires Swift 6.2+, the macOS 26 SDK or newer, and `uv`.

```sh
make build
make bundle
```

The application bundle is generated at `.build/OLoveBar.app`. Run `make run-app` to build and launch it.

## License

[GNU General Public License v3.0](LICENSE)
