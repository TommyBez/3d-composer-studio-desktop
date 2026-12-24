#!/usr/bin/env python3
"""Stage only the pinned, verified files of the multilingual Core ML model."""

import argparse
import concurrent.futures
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import urllib.parse

manifest = json.loads(Path(__file__).with_name("voice-manifest.json").read_text())
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("cache", type=Path, default=Path(".build/Voice"), nargs="?")
parser.add_argument("--stage", type=Path, help="copy the verified files into this bundle directory")
parser.add_argument("--offline", action="store_true", help="reject missing or damaged files without downloading")
args = parser.parse_args()
args.cache.mkdir(exist_ok=True, parents=True)


def valid(path, spec):
    if path.is_symlink() or not path.is_file() or path.stat().st_size != spec["bytes"]:
        return False
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            checksum.update(chunk)
    return checksum.hexdigest() == spec["sha256"]


def stage(spec):
    name = spec["file"]
    path = args.cache / name
    if not path.resolve().is_relative_to(args.cache.resolve()):
        raise ValueError(f"Invalid file path for {name}")
    if not valid(path, spec):
        if args.offline:
            raise OSError(f"{name} missing or damaged. Run python3 Benchmarks/Parakeet/fetch_speech.py to repair.")
        path.parent.mkdir(parents=True, exist_ok=True)
        url = "/".join(("https://huggingface.co", manifest["repository"], "resolve",
                        manifest["revision"], urllib.parse.quote(name)))
        with tempfile.TemporaryDirectory(dir=path.parent) as temp:
            incoming = Path(temp) / "download"
            subprocess.run(
                ["curl", "-fLsS", "--retry", "5", "--retry-all-errors", "--connect-timeout", "15",
                 "--proto", "=https", url, "-o", str(incoming)], check=True)
            if not valid(incoming, spec):
                raise OSError(f"Download did not match pinned checksum for {name}")
            incoming.replace(path)
        print("Downloaded", name, spec["bytes"], flush=True)
    if args.stage:
        target = args.stage / name
        target.parent.mkdir(exist_ok=True, parents=True)
        subprocess.run(["cp", "-c", str(path), str(target)], check=True)


with concurrent.futures.ThreadPoolExecutor(5) as pool:
    list(pool.map(stage, manifest["entries"]))
print(f'Verified {len(manifest["entries"])} files from {manifest["repository"]} at {manifest["revision"][:12]}.')
