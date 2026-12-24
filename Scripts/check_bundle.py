#!/usr/bin/env python3
"""Check a signed Orbita bundle before publishing it to dist. Never log credentials."""

import hashlib
import mmap
import os
from pathlib import Path
import sys


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def configured_keys():
    keys = [os.environ.get("AI_GATEWAY_API_KEY", "").strip()]
    env = Path(".env.local")
    if env.is_file():
        for line in env.read_text().splitlines():
            name, marker, value = line.partition("=")
            if marker and name.strip() == "AI_GATEWAY_API_KEY":
                keys.append(value.strip().strip("\"'"))
    return {key.encode() for key in keys if len(key) >= 12}


app = Path(sys.argv[1] if len(sys.argv) > 1 else "dist/Orbita.app")
root = app / "Contents"
require((root / "Info.plist").read_bytes() == Path("Bundle/Info.plist").read_bytes(), "Unexpected Info.plist")
executable = root / "MacOS/Orbita"
require(os.access(executable, os.X_OK), "Missing executable")
binary = executable.read_bytes()
require(os.fsencode(Path.cwd()) not in binary and b"/Users/" not in binary, "Private build paths found in executable")
digest = checksum(Path("Engine/target/release/liborbita_audio.a"))
require(digest.encode() in binary, "Linked engine is out of date")
# Strings of the window validation, StudioLab and LabSupport. The compiler splits literals
# of fifteen bytes or fewer into instructions, so shorter ones would never be found here.
for label in (
    b"Orbita/Validation.swift", b".build/ui-captures", b".build/evidence/", b"Benchmarks/showcase.json",
    b"cache_read_input_tokens", b"cache_creation_input_tokens", b"Claude Sonnet",
    b"google/gemini-helium", b"openai/gpt-6.2-sol",
):
    require(label not in binary, "Validation or lab code found in the application")
assets = root / "Resources"
require(not (assets / "Voice").exists(), "Unexpected speech weights in release")
for source in Path("Resources").rglob("*"):
    if source.is_file() and not source.name.startswith(".") and not any(part.endswith(".mlpackage") for part in source.parts):
        target = assets / source.relative_to("Resources")
        require(target.is_file() and checksum(target) == checksum(source), f"Invalid resource {source.name}")
models = Path(".build/Models")
compiled = models / (models / "active").read_text().strip()
for package in Path("Resources/Models").glob("*.mlpackage"):
    require((compiled / (package.stem + ".mlmodelc/coremldata.bin")).is_file(), f"Missing compiled model {package.stem}")
for source in compiled.rglob("*"):
    if source.is_file():
        target = assets / "Models" / source.relative_to(compiled)
        require(target.is_file() and checksum(target) == checksum(source), "Wrong voice model")
keys = configured_keys()
for path in app.rglob("*"):
    require(not path.is_symlink() and not path.name.startswith(".env"), "Unwanted bundle entry")
    if keys and path.is_file() and path.stat().st_size:
        with path.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as data:
            require(all(data.find(key) < 0 for key in keys), "A configured credential was found in the bundle")
print(f"Verified the engine ({digest[:12]}), resources, models and bundle contents.")
if keys:
    print("Configured AI Gateway credentials absent from the bundle.")
