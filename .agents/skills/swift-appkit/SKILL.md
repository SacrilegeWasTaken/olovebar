---
name: swift-appkit
description: Change or review OLoveBar SwiftUI and AppKit lifecycles, including widget state, native menus, window geometry, task cancellation, persistence, and system-service fallbacks.
---

# Swift and AppKit

- **State.** Trace the view's owner before changing observers. Reuse
  [GlobalModels](../../../Sources/OLoveBar/Components/GlobalModels.swift)
  and existing singletons for state that must agree across the bar and notch.
  Keep UI state and AppKit access on the main actor. Use the
  [Wi-Fi controller](../../../Sources/OLoveBar/WidgetModels/WiFiNetworksController.swift)
  as the local pattern for moving blocking calls off the main actor and
  publishing a snapshot.
- **Lifetime.** Match tasks, timers, and observers to the owning menu, window,
  or model. Check both teardown and reopen. Protect new state against a
  late result from an earlier operation. Distinguish continuous observation
  from menu-only refresh. Check native menu tracking in
  [NSMenuHosting](../../../Sources/OLoveBar/Components/NSMenuHosting.swift)
  before changing scheduling while menus are open.
- **Geometry.** Trace window frame, screen frame, and hosted SwiftUI layout
  separately in [Window.swift](../../../Sources/OLoveBar/Components/Window.swift).
  Check coordinate conversions, visible frame, and screen changes where affected.
- **Fallbacks.** Preserve typed defaults in
  [Config](../../../Sources/OLoveBar/Config/Config.swift), data compatibility
  in [NotesModel](../../../Sources/OLoveBar/WidgetModels/NotesModel.swift),
  and timeout and reconnect behavior in
  [AerospaceClient](../../../Sources/OLoveBar/AerospaceClient.swift).
  Handle missing permissions or unavailable system services at their
  integration boundaries.

Use [macOS validation](../../macos-validation.md) for the affected build and
runtime scenarios.
