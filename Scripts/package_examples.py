#!/usr/bin/env python3
"""Stage a fresh example set without copying diagnostic output or user files."""

from datetime import datetime
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

source = Path(".build/evidence")
dist = Path("dist")
dist.mkdir(exist_ok=True)
target = dist / "Examples"
if target.is_symlink() or (target.exists() and not target.is_dir()):
    raise SystemExit("Unexpected path at dist/Examples. No files replaced.")

projects = {"Night Drive": (0, 9), "After Hours": (4, 9), "Backlit": (5, 10)}
studies = ("Seven Small Steps", "Soglia sospesa", "Sunday Letters")

def stage(file, folder):
    if file.is_symlink() or not file.is_file() or file.stat().st_size==0:
        raise SystemExit(f"Missing example resource {file}")
    shutil.copyfile(file,folder/file.name)

with tempfile.TemporaryDirectory(dir=".build", prefix="examples.") as work:
    final = Path(work)/"Examples"
    final.mkdir()
    for title in (*projects, *studies):
        for extension in ("orbita","wav","mid"):
            stage(source/f"{title}.{extension}",final)
        if title in projects:
            stage(source/f"{title}.mp4",final)
            variation,count = projects[title]
            folder=final/(title+" Stems")
            folder.mkdir()
            files=sorted((source/f"Stems-{variation}").glob("*.wav"))
            if len(files)!=count or not files[-1].stem.endswith("Shared FX"):
                raise SystemExit(f"Check the exported stems for {title}")
            for file in files:
                stage(file,folder)
    guide = Path("docs/Examples.md").read_text()
    credits = Path("Benchmarks/Fixtures/README.md")
    (final/"Examples.md").write_text(guide.replace("../" + str(credits), "Backlit%20credits.md"))
    shutil.copyfile(credits, final/"Backlit credits.md")
    subprocess.run([".build/release/StudioLab", "verify-examples", str(final)], check=True)
    hashes=[]
    for file in sorted(final.rglob("*")):
        if file.is_file():
            with file.open("rb") as f:
                checksum=hashlib.sha256()
                for block in iter(lambda: f.read(1024*1024),b""):
                    checksum.update(block)
            hashes.append(f"{checksum.hexdigest()}  {file.relative_to(final)}\n")
    (final/"SHA256SUMS").write_text("".join(hashes))
    # Users can edit the supplied projects. Preserve every previous revision.
    previous=None
    if target.exists():
        previous=dist/("Examples "+datetime.now().strftime("%Y-%m-%d %H.%M.%S.%f"))
        target.rename(previous)
    try:
        final.rename(target)
    except OSError:
        if previous is not None and not target.exists():
            previous.rename(target)
        raise
    if previous:
        print("Previous examples retained in",previous)
    print("Verified",len(hashes),"files for",len(projects)+len(studies),"sessions in",target)
