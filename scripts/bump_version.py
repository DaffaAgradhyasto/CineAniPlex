#!/usr/bin/env python3
"""Bump CineAniPlex version across pubspec.yaml, webOS, Tizen, and web manifest."""

from __future__ import annotations

import argparse
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent


def bump(ver: str, build: int, kind: str) -> tuple[str, int]:
    major, minor, patch = map(int, ver.split("."))
    if kind == "major":
        major, minor, patch = major + 1, 0, 0
    elif kind == "minor":
        minor, patch = minor + 1, 0
    else:
        patch += 1
    return f"{major}.{minor}.{patch}", build + 1


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", nargs="?", choices=["patch", "minor", "major"], default="patch")
    parser.add_argument("--set", dest="set_ver", help="Set explicit version like 1.2.0+25")
    args = parser.parse_args()

    pubspec = ROOT / "pubspec.yaml"
    txt = pubspec.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$", txt, flags=re.M)
    if not m:
        raise SystemExit("Could not find version: X.Y.Z+N in pubspec.yaml")

    if args.set_ver:
        sm = re.fullmatch(r"(\d+\.\d+\.\d+)\+(\d+)", args.set_ver)
        if not sm:
            raise SystemExit("--set must match X.Y.Z+N")
        new_ver, new_build = sm.group(1), int(sm.group(2))
    else:
        new_ver, new_build = bump(m.group(1), int(m.group(2)), args.kind)

    full = f"{new_ver}+{new_build}"
    pubspec.write_text(
        re.sub(r"^version:\s*\d+\.\d+\.\d+\+\d+", f"version: {full}", txt, count=1, flags=re.M),
        encoding="utf-8",
    )

    # Sync webos/meta/appinfo.json
    appinfo = ROOT / "webos/meta/appinfo.json"
    if appinfo.exists():
        data = json.loads(appinfo.read_text(encoding="utf-8"))
        data["version"] = new_ver
        appinfo.write_text(json.dumps(data, indent=4) + "\n", encoding="utf-8")

    # Sync tizen/tizen-manifest.xml
    tizen = ROOT / "tizen/tizen-manifest.xml"
    if tizen.exists():
        tt = tizen.read_text(encoding="utf-8")
        tt = re.sub(r'(<manifest\b[^>]*\sversion=")[^"]*(")', rf"\g<1>{new_ver}\g<2>", tt, count=1)
        tizen.write_text(tt, encoding="utf-8")

    # Sync web-integration/apps-page/cineaniplex-apps-manifest.json
    manifest = ROOT / "web-integration/apps-page/cineaniplex-apps-manifest.json"
    if manifest.exists():
        data = json.loads(manifest.read_text(encoding="utf-8"))
        data["version"] = new_ver
        data["buildNumber"] = new_build
        manifest.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")

    print(f"Bumped CineAniPlex version: {m.group(1)}+{m.group(2)} -> {full}")


if __name__ == "__main__":
    main()
