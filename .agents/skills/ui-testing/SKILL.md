---
name: ui-testing
description: Verify OLoveBar behavior or layout in the locally built macOS app, including menu tracking, notch transitions, and interactions gated by system permissions.
---

# Native UI testing

1. Choose the exact user scenario and neighboring state from
   [macOS validation](../../macos-validation.md#native-scenarios). Build
   and identify the local bundle and intended running instance.
2. Establish the relevant display, Space, service availability, and permission
   state. Use disposable input where possible. Keep permission changes,
   connection changes, and writes to user data within the authorized test.
3. Interact with the bundled app using the available native UI tool. Refresh
   accessibility state before selecting an indexed element. For a transient
   menu, use the menu's current state and record the resulting user-visible
   effect. Use before/after screenshots for layout.
4. If the window or input target is lost, follow
   [macOS UI troubleshooting](../macos-ui-troubleshoot/SKILL.md) before
   retrying. For timed checks, verify input before collecting measurements
   and keep accessibility polling outside the measured interval.
5. Record app build, macOS and display state, exact steps, observed result,
   and unavailable conditions. A launch confirms startup. Interaction
   verification requires observing the intended result.
