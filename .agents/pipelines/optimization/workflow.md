# Optimization

Use to reduce cost while preserving behavior. Record delegated work under
`.planning/<task-key>/optimization/`.

1. Identify the workload, metric, baseline build, and behavior to preserve.
   Use the [profiler](../../roles/macos-profiler.md) for a repeatable baseline
   and the [investigator](../../roles/investigator.md) to trace the observed
   hotspot when the work spans multiple parts of the app.
2. Plan candidates against measured cost. Give each candidate an ID, expected
   signal, behavior parity check, and condition for rejecting it. Keep
   measurements that share a desktop or device sequential.
3. The [implementer](../../roles/implementer.md) changes one candidate at a
   time. The profiler repeats the same workload on the candidate build. The
   [reviewer](../../roles/reviewer.md) checks measurement comparability and the
   [validator](../../roles/validator.md) checks behavior parity.
4. Record before/after values, variability, trade-offs, and rejected candidates.
   If the baseline or candidate cannot be measured comparably, report the
   performance result as unverified.
