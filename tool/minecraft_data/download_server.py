#!/usr/bin/env python3
"""Downloads the official Minecraft Java server (and client) jar, checking SHA-1.

Reads Mojang's version manifest, picks the latest release (or ``--version``),
downloads that release's server jar into ``--out-dir`` (plus the client jar,
whose textures the icons come from, with ``--client``) and verifies each
against the hash Mojang publishes. Prints ``version=``, ``java=`` and ``jar=`` lines,
which GitHub Actions can append to ``$GITHUB_OUTPUT``. Standard library only.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import urllib.request
from pathlib import Path

MANIFEST = "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
ALLOWED_HOSTS = ("https://piston-meta.mojang.com/", "https://piston-data.mojang.com/")


def fetch(url: str) -> bytes:
    if not url.startswith(ALLOWED_HOSTS):
        raise SystemExit(f"Refusing to download from an unexpected host: {url}")
    with urllib.request.urlopen(url, timeout=120) as response:
        return response.read()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", help="release to download; default: latest release")
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--client", action="store_true", help="also download client.jar")
    args = parser.parse_args()

    manifest = json.loads(fetch(MANIFEST))
    version = args.version or manifest["latest"]["release"]
    if not re.fullmatch(r"[0-9A-Za-z.\-]+", version):
        raise SystemExit("Unexpected version format")
    entry = next((v for v in manifest["versions"] if v["id"] == version), None)
    if entry is None:
        raise SystemExit(f"Version {version} is not in Mojang's manifest")

    details = fetch(entry["url"])
    if hashlib.sha1(details).hexdigest() != entry["sha1"]:
        raise SystemExit("Version metadata does not match the manifest's SHA-1")
    details = json.loads(details)
    args.out_dir.mkdir(parents=True, exist_ok=True)
    for kind in ("server", "client") if args.client else ("server",):
        download = details["downloads"][kind]
        jar = fetch(download["url"])
        if hashlib.sha1(jar).hexdigest() != download["sha1"]:
            raise SystemExit(f"{kind} jar does not match Mojang's published SHA-1")
        (args.out_dir / f"{kind}.jar").write_bytes(jar)
    path = args.out_dir / "server.jar"
    print(f"version={version}")
    print(f"java={details.get('javaVersion', {}).get('majorVersion', 21)}")
    print(f"jar={path}")


if __name__ == "__main__":
    main()
