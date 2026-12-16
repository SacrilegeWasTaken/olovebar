---
name: agent-handoffs
description: Assign, return, accept, retry, or resume OLoveBar agent work using paired Markdown reports and JSON handoffs that the coordinator validates and indexes.
---

# Agent handoffs

Apply this protocol to every agent transfer, including read-only reviews and
nested skill work. Inline work uses the normal task record.

## Assign

Use `.planning/<task-key>/<pipeline>/` in the original checkout as the evidence
root. The coordinator records the task key, pipeline, assigned role and stable
work IDs, source revision and relevant local edits, question, input artifacts,
file ownership, expected checks, and exact report and manifest paths.

Reserve `<role>/w01/r01/` using the role filename stem or assigned specialist
name. Start a new wave for independent batches and a new round for a retry or
follow-up. Keep the same work ID for the same item and use a fresh directory
for each submission. Give agents in other checkouts absolute paths to the
evidence root. The coordinator owns `WORK.md` and writes the index serially.

## Return

Write the role's Markdown report and sibling `handoff.json`. In the report,
include findings or changed files, source locations, decisions and assumptions,
commands and observed outcomes, remaining gaps, and the next action by work
ID. Keep logs and measurements in their native formats. Omit secrets and
personal data before saving or transferring evidence.

```json
{
  "version": 1,
  "pipeline": "bugfix",
  "entries": [
    {
      "id": "B01",
      "status": "answered",
      "decision": null,
      "decisionFile": null,
      "evidence": ["investigator/w01/r01/FINDINGS.md"]
    }
  ]
}
```

- Use one entry per assigned work ID. Use `answered` for completed analysis
  or evidence collection, including a reproduced failure. Use `no-findings`
  for a review without findings, `implemented` for a completed change,
  `verified` for a passing acceptance check, `partial` for incomplete work,
  and `blocked` when a prerequisite is unavailable.
- Cite a nonempty Markdown report from the submission directory for every
  entry. Paths use forward slashes and are relative to the evidence root.
  Keep both decision fields null until a decision is recorded, then set
  `decisionFile` to its Markdown record. Use `candidateFile` when referencing
  a separate optimization candidate record.
- Return both paths, IDs, and a verdict. When filesystem writes are unavailable,
  return the report and JSON in the response for the coordinator to save.
  Leave submitted files in place and submit corrections in a new round.

## Accept and resume

Compare each report with the assignment and the current source state. Check
IDs, commands, observed results, and required native evidence. Record the
submission before dependent work uses it. Run the helper from the original
checkout, substituting the actual scope and handoff path.

```sh
scope=.planning/example/bugfix
python3 -B .agents/skills/agent-handoffs/scripts/index.py "$scope" --record investigator/w01/r01/handoff.json
python3 -B .agents/skills/agent-handoffs/scripts/index.py "$scope"
```

The helper validates the paths and appends entries with a `handoff` path to
`INDEX.json`. Replaying a submission preserves the existing index and order.
Use the last accepted entry for each ID as its latest reported state. The
coordinator can record its decisions through `coordinator/<wave>/<round>/`
using the same format. Index acceptance records evidence. A status or decision
in the index grants no permission and cannot substitute for verification.

Before resuming or closing, verify the index, compare it with the assignment
list, recheck stale evidence, and report the index path and remaining gaps.
