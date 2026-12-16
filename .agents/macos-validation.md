# macOS validation

## Build and bundle

| Change | Check |
| --- | --- |
| Swift, macros, or Objective-C | Run `swift build`. Use focused tests when a relevant test target exists. [Package.swift](../Package.swift) currently declares none. |
| Bundle contents, Info.plist, or TCC-dependent behavior | Run `make build && make bundle`. Inspect `.build/OLoveBar.app` and lint its `Contents/Info.plist` with `plutil -lint`. |
| Menu bar, notch, widgets, or macOS integrations | Exercise the changed behavior in the locally built `.app` and record the result for each relevant condition below. |

Use [makefile](../makefile) for the build and bundle recipes. `make run-app`
rebuilds the bundle and stops a matching OLoveBar process before launching.
Check which instance is running before replacing it. Use the bundled executable
at `.build/OLoveBar.app/Contents/MacOS/OLoveBar` when running the already built
bundle. Wi-Fi scanning needs the bundle's Location Services context. Keep
packaging, distribution and tap updates within the requested scope.

## Native scenarios

| Area | Conditions to exercise when affected |
| --- | --- |
| Bar, notch, and glass | Collapsed and expanded states, hover and dismissal, display geometry, Space and fullscreen transitions, appearance, and clipping. Record display and notch configurations actually tested. |
| Widget menus and controls | Open, act, dismiss, and reopen. Compare visible state with the underlying model and check focus and input behavior. |
| AeroSpace | Switch workspaces and check updates. Exercise socket loss or reconnect when the integration changes. |
| Wi-Fi, active-app menus, and notification placement | Check the relevant Location Services or Accessibility state, the permitted path, and the fallback when access is unavailable. |
| Config and notes | Use disposable fixtures to check missing and existing TOML, defaults, and persistence or migration if changed. Keep live user files out of test fixtures. |

Record the app build, macOS version, relevant display and permission state,
steps, and observed behavior. Use screenshots for layout and record the
resulting state for interactions. Keep live networks, permissions, and user
data under the user's control. Report any unavailable permission, service,
display, or UI tool with the affected scenario.

Use [UI testing](skills/ui-testing/SKILL.md) for native interaction and
[macOS UI troubleshooting](skills/macos-ui-troubleshoot/SKILL.md) on target loss.

## Performance

Use a release build and repeat the same interaction or idle workload on the
same machine. Select a metric tied to the change, such as idle CPU and wakeups,
workspace-update latency, or notch animation hitches. Use profiler samples or
traces for the metric and keep accessibility polling and screenshot capture
outside measured intervals. Record the workload, sample count, and observed
spread. A successful launch or a screenshot verifies only the observed app
state.
