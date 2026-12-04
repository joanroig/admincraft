#!/usr/bin/env python3
"""Downloads the official Minecraft Java server jar and checks its SHA-1.

Reads Mojang's version manifest, picks the latest release (or ``--version``),
downloads that release's server jar into ``--out-dir`` and verifies it against
the hash Mojang publishes. Prints ``version=``, ``java=`` and ``jar=`` lines,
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
    server = details["downloads"]["server"]
    jar = fetch(server["url"])
    if hashlib.sha1(jar).hexdigest() != server["sha1"]:
        raise SystemExit("Server jar does not match Mojang's published SHA-1")

    args.out_dir.mkdir(parents=True, exist_ok=True)
    path = args.out_dir / "server.jar"
    path.write_bytes(jar)
    print(f"version={version}")
    print(f"java={details.get('javaVersion', {}).get('majorVersion', 21)}")
    print(f"jar={path}")


if __name__ == "__main__":
    main()
