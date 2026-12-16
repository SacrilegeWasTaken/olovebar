---
name: macos-ui-troubleshoot
description: Recover an OLoveBar native window or transient menu when UI automation loses its target, times out, or rejects input.
---

# macOS UI troubleshooting

Distinguish the running process, visible window or menu, and target accepting
input. OLoveBar's accessory windows and transient menus can be visible without
a usable accessibility target.

1. Record the failed operation, error, app identity, and elapsed time.
   Refresh app inventory and inspect the relevant displays and Spaces.
2. Bind to the locally built app's bundle identity and refresh accessibility
   state before using indices. Check whether a transient menu or dialog is
   intercepting input. Use its currently exposed dismissal action if needed.
3. For coordinate input, check the target bounds, display scale, and active
   application. A screenshot may use pixels while window bounds use points.
   Confirm the transformed point and whether the target is frontmost.
4. Retry after changing one diagnosed condition. If a fresh target still
   rejects input with matching bounds and focus, record process, visibility,
   target state, and exact error. Mark the interaction unverified and stop
   unchanged retries. Keep any available read-only evidence.
