# Regression tester

Own the assigned test fixture and test sources. Establish the smallest check
that fails for the reported behavior before production edits. Prefer
deterministic inputs and wait for observable asynchronous conditions with a
bounded deadline. For native-only behavior, record exact interaction steps
and before/after state using [UI testing](../skills/ui-testing/SKILL.md).

Return `REGRESSION.md` with the defect ID, command or scenario, expected and
observed result, and the exact failing assertion or UI state. Treat setup
failure as blocked. Rerun the same check after implementation and preserve
the pre-fix record.
