# macOS validation

## Build and bundle

| Change | Check |
| --- | --- |
| Swift, macros, or Objective-C | Run `swift build` and `swift test`. Use the focused tests in the `OLoveBarTests` target when investigating a change. |
| Bundle contents, Info.plist, or TCC-dependent behavior | Run `make build && make bundle`. Inspect `.build/OLoveBar.app` and lint its `Contents/Info.plist` with `plutil -lint`. |
| Menu bar, notch, widgets, or macOS integrations | Exercise the changed behavior in the locally built `.app` and record the result for each relevant condition below. |

Use [makefile](../makefile) for the build and bundle recipes. `make run-app`
rebuilds the bundle and stops a matching OLoveBar process before launching.
Check which instance is running before replacing it. Use the bundled executable
at `.build/OLoveBar.app/Contents/MacOS/OLoveBar` when running the already built
bundle. Wi-Fi scanning needs the bundle's Location Services context. Keep
packaging, distribution and tap updates within the requested scope.

## Platform compatibility

Supporting every macOS release from 26.0 onward is mandatory. Source changes
must compile with the macOS 26 SDK and the current SDK, retain a deployment
target of macOS 26.0, and handle newer runtime APIs and private integration
capabilities through appropriate checks and safe fallbacks.

For the compatibility matrix, build against the oldest supported SDK and the
current SDK using explicit installed SDK paths and separate audit scratch
directories. For example, when the oldest installed SDK is 26.5:

```sh
swift build --build-system native \
  --scratch-path .build/compat-sdk26 \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --triple arm64-apple-macos26.0 -v
swift test --build-system native \
  --scratch-path .build/compat-sdk26 \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --triple arm64-apple-macos26.0
```

Repeat with the explicit current SDK path and a different scratch directory.
Use the actual macOS 26.0 SDK when available; if only a later 26.x SDK is
installed, record that limitation. The native engine is the explicit-SDK audit
path while available. The default SwiftBuild engine may select the toolchain's
default SDK despite the `--sdk` flag. Inspect verbose target Swift compiler
`-sdk` and `-target` arguments and Clang `-isysroot` and deployment-target
arguments to verify the SDK and target actually used; host macro compilation
can use the host SDK. Do not infer the compilation SDK from Mach-O metadata
alone.

Use `vtool -show-build` on the application executable and verify
`LSMinimumSystemVersion` in the bundle Info.plist. Both must retain a minimum
of macOS 26.0. Note build-system or test-framework limitations separately from
product source errors.

Exercise affected behavior on available supported macOS runtimes using
locally built bundles. Record the SDK, compiler, deployment target, runtime
version and concrete checks for each matrix entry. Explicitly identify any
untested SDK or runtime; a compile check or launch is not a substitute for
interaction tests on that OS.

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
