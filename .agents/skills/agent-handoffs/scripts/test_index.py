"""Exercise the handoff recorder with isolated planning directories."""

import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from index import verify


class HandoffTests(unittest.TestCase):
    """Check acceptance order, evidence boundaries, and index integrity."""

    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.task = Path(scratch.name).resolve() / ".planning" / "example"

    def submit(self, pipeline="general", directory="investigator/w01/r01", **fields):
        """Write a sample submission and return its path relative to the evidence root."""
        self.root = self.task / pipeline
        self.index = self.root / "INDEX.json"
        folder = self.root / directory
        folder.mkdir(parents=True, exist_ok=True)
        self.report = folder / "REPORT.md"
        self.report.write_text("# Evidence\n", encoding="utf-8")
        entry = {
            "id": "G01",
            "status": "partial",
            "decision": None,
            "decisionFile": None,
            "evidence": [f"{directory}/REPORT.md"],
        }
        entry.update(fields)
        self.document = {"version": 1, "pipeline": pipeline, "entries": [entry]}
        self.path = folder / "handoff.json"
        self.path.write_text(json.dumps(self.document), encoding="utf-8")
        return f"{directory}/handoff.json"

    def test_replay_and_retry_preserve_history(self):
        first = self.submit(status="blocked")
        self.assertEqual(verify(self.root, first), 1)
        original = self.index.read_bytes()
        self.assertEqual(verify(self.root, first), 1)
        self.assertEqual(self.index.read_bytes(), original)

        second = self.submit(directory="investigator/w01/r02", status="answered")
        self.assertEqual(verify(self.root, second), 2)
        self.assertEqual(verify(self.root, first), 2)
        entries = json.loads(self.index.read_text(encoding="utf-8"))["entries"]
        self.assertEqual([entry["status"] for entry in entries], ["blocked", "answered"])
        self.assertEqual([entry["handoff"] for entry in entries], [first, second])

    def test_accepts_all_routes_and_decision_records(self):
        for pipeline in ("bugfix", "feature", "general", "optimization"):
            with self.subTest(pipeline=pipeline):
                path = self.submit(
                    pipeline,
                    "coordinator/w02/r01",
                    status="verified",
                    decision="accept",
                    decisionFile="coordinator/w02/r01/REPORT.md",
                )
                self.assertEqual(verify(self.root, path), 1)
                self.assertEqual(verify(self.root), 1)

    def test_rejects_invalid_submission_without_changing_index(self):
        first = self.submit()
        verify(self.root, first)
        original = self.index.read_bytes()
        for fields in (
            {"id": ""},
            {"status": "unknown"},
            {"decision": "accept"},
            {"evidence": []},
            {"evidence": ["../other/REPORT.md"]},
            {"evidence": ["investigator/w01/r01/REPORT.md"]},
            {"evidence": ["reviewer/w01/r01/REPORT.md#result"]},
            {"candidateFile": "missing.json"},
        ):
            with self.subTest(fields=fields):
                invalid = self.submit(directory="reviewer/w01/r01", **fields)
                with self.assertRaises(ValueError):
                    verify(self.root, invalid)
                self.assertEqual(self.index.read_bytes(), original)

    def test_rejects_duplicate_ids_wrong_pipeline_and_wrong_version(self):
        name = self.submit()
        entry = self.document["entries"][0]
        for fields in (
            {"entries": [entry, entry]},
            {"pipeline": "bugfix"},
            {"version": True},
        ):
            with self.subTest(fields=fields):
                invalid = dict(self.document, **fields)
                self.path.write_text(json.dumps(invalid), encoding="utf-8")
                with self.assertRaises(ValueError):
                    verify(self.root, name)
                self.assertFalse(self.index.exists())

    def test_detects_modified_manifest_and_lost_evidence(self):
        name = self.submit()
        verify(self.root, name)
        self.submit(status="verified")
        with self.assertRaises(ValueError):
            verify(self.root, name)
        self.submit()
        self.report.unlink()
        with self.assertRaises(ValueError):
            verify(self.root)
        self.report.symlink_to(self.index)
        with self.assertRaises(ValueError):
            verify(self.root)

    def test_rejects_duplicate_json_fields(self):
        name = self.submit()
        original = self.path.read_text(encoding="utf-8")
        self.path.write_text('{"version": 1,' + original[1:], encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Duplicate JSON field"):
            verify(self.root, name)


if __name__ == "__main__":
    unittest.main()
