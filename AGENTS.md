# OLoveBar agent guide

OLoveBar is a macOS menu bar and notch app built with SwiftUI and AppKit.
Use [Package.swift](Package.swift) for toolchain and target requirements and
[README.md](README.md) for user-facing behavior.

Inspect the working copy with `sl status`, use `tree` for layout, `rg` for
content, and `fd` for paths. Preserve existing edits. Use Sapling for version
control. Commit, push, or merge only when the user explicitly requests that
operation. Keep repository text and commit messages in English.

## Choose a route

| Requested outcome | Route |
| --- | --- |
| Restore expected behavior, including correcting a performance regression | [Bug fix](.agents/pipelines/bugfix/workflow.md) |
| Add or intentionally change behavior | [Feature](.agents/pipelines/feature/workflow.md) |
| Reduce CPU, memory, latency, or wakeups while preserving behavior | [Optimization](.agents/pipelines/optimization/workflow.md) |
| Investigate, document, maintain, or refactor while preserving behavior | [General](.agents/pipelines/general/workflow.md) |

Before research, read the selected route and the [shared workflow](.agents/workflow.md).

## Skills

| Skill | When to read |
| --- | --- |
| [Agent handoffs](.agents/skills/agent-handoffs/SKILL.md) | Assign, return, accept, retry, or resume work between agents |
| [Swift and AppKit](.agents/skills/swift-appkit/SKILL.md) | Change or review window, widget, task, observer, or system-service lifecycles |
| [UI testing](.agents/skills/ui-testing/SKILL.md) | Verify a native interaction or visual change in the bundled app |
| [macOS UI troubleshooting](.agents/skills/macos-ui-troubleshoot/SKILL.md) | Recover a missing window, stale accessibility target, or rejected native input |

Follow [macOS validation](.agents/macos-validation.md) for source builds, bundles,
and platform integration checks.

## Find the owning code

- Start in [OLoveBar.swift](Sources/OLoveBar/OLoveBar.swift) for startup and
  [Components/Window.swift](Sources/OLoveBar/Components/Window.swift) for window
  lifecycle and notch geometry.
- Start in [BarWidgetViews](Sources/OLoveBar/BarWidgetViews) or
  [NotchWidgetViews](Sources/OLoveBar/NotchWidgetViews) for interactions and in
  [WidgetModels](Sources/OLoveBar/WidgetModels) for widget state and system
  events. Reuse the existing shared models and keep AppKit and UI state on the
  main actor. Keep blocking system work off it.
- Start in [Config.swift](Sources/OLoveBar/Config/Config.swift) for TOML keys and
  defaults. Preserve existing user config and notes data unless the task calls
  for a migration.
- Check [AerospaceClient.swift](Sources/OLoveBar/AerospaceClient.swift) and the
  widget model for workspace behavior. Check
  [NotificationPlacementController.swift](Sources/OLoveBar/Notifications/NotificationPlacementController.swift)
  for Accessibility-driven banner placement.
