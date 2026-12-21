#!/usr/bin/env python3
"""
Release helper for OLoveBar.

Responsibilities:
- Read version from VERSION
- Ensure .build/OLoveBar.dmg exists
- Compute sha256 for the DMG
- Generate / update Homebrew casks in $TAP_DIR/Casks:
  - olovebar@<version>.rb
  - olovebar.rb (current release)
- Commit the generated casks and push with Sapling.

Usage:

  TAP_DIR=/path/to/homebrew-tap VERSION=1.0.0 uv run Script/Tap.py

Environment:
- VERSION          (required) — release version.
- TAP_DIR          (required) — tap repository root containing Casks/.
- RELEASE_TAG      (optional) — published tag, defaults to VERSION.
- CODEBERG_OWNER   (optional) — Codeberg owner (default: sacrilegewastaken).
- CODEBERG_REPO    (optional) — Codeberg repository (default: olovebar).
"""

from __future__ import annotations
import hashlib
import os
import subprocess
import sys
from pathlib import Path


def read_version() -> str:
    version = os.getenv("VERSION")
    if not version:
        print("ERROR: VERSION environment variable is not set.", file=sys.stderr)
        sys.exit(1)
    return version.strip()


def sha256_hex(path: Path) -> str:
    if not path.exists():
        print(f"ERROR: DMG not found at {path}", file=sys.stderr)
        sys.exit(1)

    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def write_casks(
    tap_dir: Path,
    version: str,
    sha256: str,
    owner: str = "sacrilegewastaken",
    repo: str = "olovebar",
    release_tag: str | None = None,
) -> None:
    casks_dir = tap_dir / "Casks"
    casks_dir.mkdir(parents=True, exist_ok=True)

    template = """cask "{token}" do
  version "{version}"
  sha256 "{sha256}"

  url "https://codeberg.org/{owner}/{repo}/releases/download/{release_tag}/OLoveBar.dmg"
  name "OLoveBar"
  desc "Menu bar utility"
  homepage "https://codeberg.org/{owner}/{repo}"

  postflight_steps do
    if_path_exists "OLoveBar.app", base: :staged_path do
      run "/usr/bin/xattr", args: ["-r", "-d", "com.apple.quarantine", "{{{{staged_path}}}}/OLoveBar.app"],
                            must_succeed: false
    end

    if_path_exists "OLoveBar.app", base: :appdir do
      run "/usr/bin/xattr", args: ["-r", "-d", "com.apple.quarantine", "{{{{appdir}}}}/OLoveBar.app"],
                            must_succeed: false
    end
  end

  app "OLoveBar.app", target: "#{{appdir}}/OLoveBar.app"

  uninstall quit: "com.sacrilegewastaken.olovebar"

  zap trash: [
    "~/Library/Preferences/com.sacrilegewastaken.olovebar.plist",
    "~/Library/Application Support/OLoveBar",
  ]
end
"""

    for token in (f"olovebar@{version}", "olovebar"):
        path = casks_dir / f"{token}.rb"
        path.write_text(template.format(token=token, version=version, sha256=sha256,
                                        owner=owner, repo=repo, release_tag=release_tag or version), encoding="utf-8")
        print(f"✅ Wrote {path}")


def sl_commit_and_push(tap_dir: Path, version: str) -> None:
    """Commit only the generated casks and push the tap's main branch."""
    print(f"Running Sapling commit/push in {tap_dir}...")
    paths = [f"Casks/olovebar@{version}.rb", "Casks/olovebar.rb"]

    def run(cmd: list[str]) -> str:
        result = subprocess.run(
            cmd,
            cwd=tap_dir,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        if result.stdout.strip():
            print(result.stdout.rstrip())
        if result.returncode != 0:
            print(f"ERROR: {' '.join(cmd)} failed with code {result.returncode}:", file=sys.stderr)
            if result.stderr.strip():
                print(result.stderr.rstrip(), file=sys.stderr)
            sys.exit(result.returncode)
        return result.stdout.strip()

    unknown = run(["sl", "status", "-u", "-n", "--", *paths]).splitlines()
    if unknown:
        run(["sl", "add", "--", *unknown])
    if run(["sl", "status", "--", *paths]):
        run(["sl", "commit", "-m", f"Update OLoveBar to version {version}", "--", *paths])
    run(["sl", "path"])
    run(["sl", "push", "--to", "main"])
    print("✅ Pushed changes to remote.")


def main() -> None:
    tap_env = os.getenv("TAP_DIR")
    if not tap_env:
        print("ERROR: TAP_DIR environment variable is not set.", file=sys.stderr)
        sys.exit(1)

    tap_dir = Path(tap_env).expanduser().resolve()
    if not tap_dir.exists():
        print(f"ERROR: tap-dir {tap_dir} does not exist.", file=sys.stderr)
        sys.exit(1)

    dmg_path = Path(".build/OLoveBar.dmg")

    owner = os.getenv("CODEBERG_OWNER", "sacrilegewastaken")
    repo = os.getenv("CODEBERG_REPO", "olovebar")

    version = read_version()
    sha_hex = sha256_hex(dmg_path)

    print(f"Version: {version}")
    print(f"DMG: {dmg_path}")
    print(f"sha256: {sha_hex}")

    write_casks(tap_dir, version, sha_hex, owner=owner, repo=repo,
                release_tag=os.getenv("RELEASE_TAG"))
    sl_commit_and_push(tap_dir, version)


if __name__ == "__main__":
    main()

