# Olovebar

![Swift](https://img.shields.io/badge/Swift-5.9+-orange.svg)
![Platform](https://img.shields.io/badge/platform-macOS-lightgrey.svg)
![License](https://img.shields.io/badge/license-MIT-blue.svg)
![SwiftUI](https://img.shields.io/badge/SwiftUI-✓-green.svg)

**Olovebar** is a Swift-based, fully customizable menu bar inspired by Apple's **Liquid Glass** design philosophy.

<p align="center">
  <img src="Resources/logobgfree.png" alt="OLoveBar Icon" width="512" />
</p>

All widgets are clickable and behave like native macOS menu bar widgets.
Right-click the Apple logo and choose **Settings…** to open the native settings
window. Use **Bar & Notch**, **Widgets**, or **Notifications** to adjust those
parts of the app, then click **Save** to keep your changes.

The **AeroSpace widget** subscribes to workspace and window events over AeroSpace's
Unix socket. It shows workspaces across displays and checks for updates after
10 seconds without a refresh to catch moves and closes without an event.
Existing shell callbacks to OLoveBar's localhost port 43551 can be removed.

Open the **Notes** widget and expand a note to edit its title. The dot beside
the icon is yellow when today's list has incomplete notes and green when all
of today's notes are complete.

---

## Roadmap

### Completed

- [x] Notch View
- [x] Menu items
- [x] Configurations
- [x] Volume controls like native
- [x] Aerospace fancy UI
- [x] Migration from timers to system notifications
- [x] Good performance
- [x] Power widget like native
- [x] Notch fancy animations
- [x] No notch background while expanded
- [x] Invisible notch on screenshots
- [x] Notch menu items centered below button like in native bar
- [x] Aerospace updates through notifications
- [x] WiFi widget optional name configuration
- [x] Migrate from `SwiftUI` popover to `NSMenu` everywhere
- [x] Notch Player Widget
- [x] Deep Aerospace integration with Aerospace to increase UI reaction speed.
- [x] System Notification offset controls.
- [x] Keyboard brightness controls in Notch
- [x] Better and fast animations
- [x] WiFi controls like native menu bar

### Planned

- [ ] Battery controls like native menu bar
- [ ] Aerospace widget color configurations
- [ ] Notch window configurations
- [ ] Notch all control center widgets
- [ ] Tinting app icons
- [ ] CPU widget
- [ ] Memory Widget
- [ ] NetLoad Widget
- [ ] Widget reordering
- [ ] Removing/Adding widgets into the bar
---

## Requirements

- macOS 26+
- [AeroSpace](https://github.com/nikitabobko/AeroSpace) 0.21 or newer for the workspace widget

---

# Installation

**Homebrew**
```sh
# pointing to codeberg tap repo
brew tap sacrilegewastaken/tap https://codeberg.org/sacrilegewastaken/tap.git
# pointing to github tap repo
brew tap SacrilegeWasTaken/tap
# now install
brew install --cask olovebar
```

**Nix**
Add this to your flake inputs
```nix
inputs = {
  ...
  olovebar.url = "git+https://codeberg.org/sacrilegewastaken/olovebar.git";
};
```

And this to your system packages
```nix
environment.systemPackages = [
  olovebar.packages.aarch64-darwin.default
];
```
You can also use nix-homebrew, you can check the configuration in my [nix repository](https://codeberg.org/sacrilegewastaken/nix)
## Screenshots

<h4 align="center">UnixPrn Setup</h4>

<p align="center">
  <img src="Assets/unixprn.png" alt="UNIXPRN"/>
</p>

<h4 align="center">Updated Notch</h4>

<p align="center">
  <img src="Assets/notch.png" alt="Updated Notcg"/>
</p>

<h4 align="center">0.4.X collage</h4>

![Visuals](Assets/collage.png)
