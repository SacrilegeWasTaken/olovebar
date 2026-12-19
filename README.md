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
The **Widgets** pane also controls visibility of each bar widget. If the Apple
logo is hidden, right-click an empty part of the bar to open settings.

The **AeroSpace widget** subscribes to workspace and window events over AeroSpace's
Unix socket. It shows workspaces across displays and checks for updates after
10 seconds without a refresh to catch moves and closes without an event.
Existing shell callbacks to OLoveBar's localhost port 43551 can be removed.

Open the **Notes** widget and expand a note to edit its title. The dot beside
the icon is yellow when today's list has incomplete notes and green when all
of today's notes are complete.

The calendar in the expanded notch shows upcoming events within seven days from calendars
connected to macOS, including Google accounts added in System Settings. Click
**Connect Calendar** to grant access; click the calendar again to open Calendar.
All-day events are included; cancelled events are excluded. If access is denied, click the widget
to open the calendar privacy settings. OLoveBar uses the macOS calendar store;
connected accounts may synchronize events with their providers.

The notch cycles through upcoming calendar events and notes dated today or later every five seconds.
Swipe horizontally or select a dot to switch manually; automatic rotation resumes
after 15 seconds. The calendar and notes follow their widget visibility settings.
When there are many items, the indicator shows a moving selection of dots and the
current position. In Settings, widget visibility, ordering, and placement on the
left or right side of the bar can be changed independently.

The date and time widget shows a dot when today has events. Click it to browse the daily
schedule or select a different day. Open Calendar to create or edit events.

## Notion tasks

OLoveBar can synchronize notes with a Notion data source. In Notion, create a
dedicated database with these exact properties: `Name` (title), `Date` (date),
`Done` (checkbox), `Notes` (text), and `Local ID` (text). Create a Notion API
token with access to the database and read, insert, and update permissions; see
the [Notion API guide](https://developers.notion.com/guides/notion-api/quick-start).
Connect the database to the integration when using an internal integration.

In **Settings → Integrations**, enter the token and data source ID. Alternatively,
enter the database ID and click **Find Data Source** if the database contains
exactly one data source. Click **Save Connection**, then enable **Notion Sync**.
The token is stored in macOS Keychain. The ChatGPT Notion connection must be
authorized separately to access the same database.

After a successful connection, existing local notes are queued automatically.
Synchronization runs after edits, periodically, and on **Sync Now**. Offline
changes remain local and are retried when access returns; new Notion tasks are
also pulled into Notes. Deleting a linked note moves its Notion page to the trash.
The integration matches previously uploaded notes by Local ID. If a create
request has an uncertain result, it checks for that ID and stops rather than
blindly creating another page. Settings identify notes that need manual review.
Similar titles without matching IDs are held for review rather than merged.
Notion does not enforce unique Local IDs, so concurrent independent clients can
still create duplicates; use a single synchronizing instance for the same notes.
When conflicting changes are detected, settings offer a choice of version and
keep a local-only copy of the other version. A Notion change made between the last
read and an update may still be overwritten because the update is not atomic
with the preceding read.

The integration accepts plain text and date-only values in the listed fields.
Formatted text, links, mentions, date ranges, times, and potentially truncated
text are rejected to avoid silently changing them. An unsupported entry currently
stops synchronization until it is corrected in Notion. Notes without a date
appear under today without changing their Notion date.

For comments, enable **Read comments** and **Insert comments** in the Notion
integration's capabilities. A linked note shows its unresolved page comments
inline when expanded and can add a new page comment. Comments are not available until the note has synced
to Notion. Notion's public API does not include resolved comments in this list.
Attachments are indicated but must be opened in Notion. Recent comments, drafts,
and queued sends are stored locally; cached author avatars remain available
offline. Queued comments are retried when the connection returns while OLoveBar
is running. After an uncertain send, check the original page before allowing a
retry. Author names and avatars depend on the integration's user capabilities.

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
