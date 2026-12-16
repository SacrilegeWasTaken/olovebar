# Bug fix

Use to restore expected behavior, including performance regressions. Record
delegated work under `.planning/<task-key>/bugfix/`.

1. Have the [investigator](../../roles/investigator.md) identify the current
   contract, expected and actual result, triggering state, and first boundary
   where they diverge. Preserve a before-fix reproduction when possible.
2. Use the [regression tester](../../roles/regression-tester.md) to establish a
   red check before production edits. For a macOS-only failure, use an exact
   native scenario with an observable failure. For a performance regression,
   use the [profiler](../../roles/macos-profiler.md) to capture the failing
   workload and the metric that establishes the regression.
3. Give the [implementer](../../roles/implementer.md) the accepted reproduction
   and constrain the fix to restoring the contract. Use the
   [reviewer](../../roles/reviewer.md) for changes across window lifecycles,
   persistence, or system boundaries.
4. The [validator](../../roles/validator.md) reruns the same check after the fix
   and checks a neighboring normal or fallback path. Keep the defect ID and
   report any condition that remains unverified.
