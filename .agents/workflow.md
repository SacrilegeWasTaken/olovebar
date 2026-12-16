# OLoveBar task workflow

## Shared stages

1. **Intake.** Identify the requested outcome, scope, and existing local changes.
   Split independently verifiable outcomes and route them in dependency order.
2. **Research.** Find the owning code and current contract. Capture a
   reproduction, baseline, or source evidence, depending on the route.
3. **Plan.** Name the affected entry point, observable acceptance criteria,
   files or boundaries, required checks, and any environment prerequisites.
4. **Plan check.** Confirm that each criterion has a check, the sequence is
   executable, and any unresolved decision is visible. Revisit this step when
   the scope changes.
5. **Execution.** Make the smallest coherent change. Update user documentation
   when behavior, setup, or configuration changes.
6. **Verification.** Run the applicable checks and inspect the final diff and
   working copy, including new files. Report the command or manual scenario,
   observed outcome, and any checks that remain unverified.

Handle small tasks inline. For multi-step work that may need resumption,
record decisions and results under `.planning/<task-key>/<route>/WORK.md` in
the original checkout. Keep logs, screenshots, and traces alongside that
record and omit personal data. On resume, compare the recorded revision and
affected files with the current checkout and continue from the first
incomplete stage. Use the current checkout unless isolation is requested
or needed to protect overlapping edits.

## Roles and delegation

The root follows the [coordinator role](roles/coordinator.md) and integrates the
result. Each route names the relevant specialist roles. Delegate independent
investigation, profiling, or review when it materially improves verification
and agent tools are available. Keep tightly coupled edits with one owner. When
independent review is unavailable, perform the review inline and identify it as
a self-review.

Use the selected role file as the task instructions when dispatching through
the host's agent tool. Give each delegate the route, exact question or edit
boundaries, source state, and expected evidence. Delegates follow their assigned
route and return work through [agent handoffs](skills/agent-handoffs/SKILL.md).
Only the coordinator dispatches, advances stages, and accepts submissions into
`INDEX.json`.
