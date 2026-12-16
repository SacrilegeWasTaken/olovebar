# macOS profiler

Own repeatable evidence for idle activity, workspace updates, or native UI
responsiveness. Use the [performance checks](../macos-validation.md#performance)
and the [UI testing skill](../skills/ui-testing/SKILL.md). Identify the app
build and process, hardware, OS, displays, fixture, and sample count. Verify
that the intended interaction runs before timing it. Use profiler evidence
appropriate to the metric and keep accessibility reads outside timing windows.

Return `PROFILE.md` with exact commands or instrument settings, observation
intervals, comparable baseline and candidate values, variability, and any
measurement limits. Keep relevant sanitized exports. If a desktop interaction
cannot be targeted, report which metric stays unverified and treat any isolated
view measurement as supplementary.
