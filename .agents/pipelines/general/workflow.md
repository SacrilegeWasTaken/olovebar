# General

Use for investigation, documentation, maintenance, and behavior-preserving
refactoring. Record delegated work under `.planning/<task-key>/general/`.

1. Define the question or deliverable and what would answer or verify it.
   Assign an [investigator](../../roles/investigator.md) when independent
   source inspection helps. Keep product files read-only for investigations.
2. For an authorized change, give the [implementer](../../roles/implementer.md)
   the affected files and contract to preserve. If evidence reveals a defect
   or requested behavior change, reassess the route before implementing it.
3. The [validator](../../roles/validator.md) checks source references and
   documented commands, or exercises the affected entry point for refactors.
   Report findings with source locations and state remaining uncertainty.
