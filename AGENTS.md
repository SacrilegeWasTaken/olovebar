# OLoveBar agent guide

OLoveBar is a macOS menu bar and notch app built with SwiftUI and AppKit.
Use [Package.swift](Package.swift) for toolchain and target requirements and
[README.md](README.md) for user-facing behavior.

Inspect the working copy with `sl status`, use `tree` for layout, `rg` for
content, and `fd` for paths. Preserve existing edits. Use Sapling for version
control. Commit, push, or merge only when the user explicitly requests that
operation. Keep repository text and commit messages in English.

## Platform compatibility (mandatory)

OLoveBar must support every macOS release from 26.0 onward. All changes must
preserve that requirement, including builds with the macOS 26 SDK and current
SDK. Do not raise the minimum deployment target or introduce an API that
requires a newer SDK or runtime without a compatible implementation.

Verify both the API's SDK declaration and its runtime availability. A runtime
availability check cannot make an undeclared SDK symbol compile. Guard
optional private symbols and their ABI, and provide a safe fallback when
they are unavailable. A missing optional capability must not break app startup
or unrelated widget behavior.

Follow the [compatibility validation](.agents/macos-validation.md#platform-compatibility)
matrix with the oldest supported SDK, the current SDK, and available macOS
runtimes. Report exactly which SDKs and runtimes were verified and which
remain untested. Build success alone does not establish runtime compatibility.

## Efficient validation

Follow the [validation strategy](.agents/macos-validation.md#validation-strategy)
in every pipeline. Select checks by the actual affected inputs, use focused
regressions during development, and reuse verified results across agents when
their inputs and environment still match. Run the required final compatibility
and release gates once for the final inputs. Do not repeat unchanged builds or
tests solely because work passed between agents. Never skip or weaken a failing
test to pass a gate.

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
