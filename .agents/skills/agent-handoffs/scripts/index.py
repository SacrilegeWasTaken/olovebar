"""Validate agent handoffs and record accepted entries in a pipeline-local index."""

import argparse
import json
from pathlib import Path
import re
from tempfile import NamedTemporaryFile


PIPELINES = {"bugfix", "feature", "general", "optimization"}
STATUSES = ("answered", "no-findings", "implemented", "verified", "partial", "blocked")
HANDOFF_PATH = re.compile(r"[a-z0-9][a-z0-9-]*/w[0-9]{2,}/r[0-9]{2,}/handoff\.json")


def _require(condition, message):
    if not condition:
        raise ValueError(message)


def _unique_keys(pairs):
    fields = {}
    for key, value in pairs:
        _require(key not in fields, f"Duplicate JSON field: {key}")
        fields[key] = value
    return fields


def _invalid_number(value):
    raise ValueError(f"Invalid JSON number: {value}")


def _read(path):
    data = json.loads(
        path.read_text(encoding="utf-8"),
        object_pairs_hook=_unique_keys,
        parse_constant=_invalid_number,
    )
    _require(isinstance(data, dict) and type(data.get("version")) is int
             and data["version"] == 1, f"Expected version 1 in {path}")
    _require(isinstance(data.get("entries"), list) and data["entries"],
             f"Missing entries in {path}")
    return data


def _file(root, value):
    _require(isinstance(value, str) and value and "\\" not in value and "#" not in value,
             "Expected a relative file path without an anchor")
    relative = Path(value)
    path = root / relative
    _require(not relative.is_absolute() and ".." not in relative.parts
             and relative.as_posix() == value and path.resolve() == path,
             f"Unsafe evidence path: {value}")
    _require(path.is_file() and path.stat().st_size > 0, f"Missing or empty evidence: {value}")
    return path


def _submission(root, name):
    _require(isinstance(name, str) and HANDOFF_PATH.fullmatch(name), "Invalid handoff path")
    path = _file(root, name)
    document = _read(path)
    _require(document.get("pipeline") == root.name, f"Wrong pipeline in {name}")
    seen = set()
    for entry in document["entries"]:
        _require(isinstance(entry, dict) and "handoff" not in entry, "Expected an unindexed entry")
        identity = entry.get("id")
        _require(isinstance(identity, str) and identity.strip(), f"Missing work ID in {name}")
        _require(identity not in seen, f"Duplicate ID in {name}: {identity}")
        seen.add(identity)
        _require(entry.get("status") in STATUSES, f"Invalid status for {identity}")
        _require(isinstance(entry.get("evidence"), list), f"Missing evidence for {identity}")
        evidence = [_file(root, reference) for reference in entry["evidence"]]
        _require(any(report.parent == path.parent and report.suffix == ".md" for report in evidence),
                 f"Missing local Markdown report for {identity}")
        _require("decision" in entry and "decisionFile" in entry,
                 f"Missing decision fields for {identity}")
        decision, source = entry["decision"], entry["decisionFile"]
        if decision is not None or source is not None:
            _require(isinstance(decision, str) and decision.strip() and _file(root, source).suffix == ".md",
                     f"Invalid decision for {identity}")
        if entry.get("candidateFile") is not None:
            _file(root, entry["candidateFile"])
        yield dict(entry, handoff=name)


def _write_index(index, entries):
    payload = json.dumps({"version": 1, "entries": entries}, allow_nan=False, indent=2) + "\n"
    output = NamedTemporaryFile("w", dir=index.parent, encoding="utf-8", delete=False)
    temporary = Path(output.name)
    try:
        with output:
            output.write(payload)
        temporary.replace(index)
    finally:
        temporary.unlink(missing_ok=True)


def verify(scope, record=None):
    """Validate accepted records and optionally append a handoff through an atomic replacement."""
    root = Path(scope).absolute()
    _require(root.is_dir() and root.resolve() == root and root.parent.parent.name == ".planning"
             and root.name in PIPELINES, "Use the original .planning/<task-key>/<pipeline> directory")
    index = root / "INDEX.json"
    _require(not index.is_symlink(), "Index must not be a symlink")
    entries = _read(index)["entries"] if index.exists() else []
    accepted = {}
    for entry in entries:
        _require(isinstance(entry, dict) and isinstance(entry.get("handoff"), str),
                 "Expected an indexed handoff")
        accepted.setdefault(entry["handoff"], None)
    expected = [entry for handoff in accepted for entry in _submission(root, handoff)]
    _require(entries == expected, "Index differs from accepted handoffs")
    if record is not None and record not in accepted:
        entries.extend(_submission(root, record))
        _write_index(index, entries)
    _require(entries, "No accepted handoffs")
    return len(entries)


def _main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scope", type=Path)
    parser.add_argument("--record", help="Handoff path relative to the pipeline scope")
    args = parser.parse_args()
    try:
        print(f"Verified {verify(args.scope, args.record)} indexed entries")
    except (ValueError, OSError, RuntimeError) as error:
        parser.exit(1, f"Invalid handoff: {error}\n")


if __name__ == "__main__":
    _main()
