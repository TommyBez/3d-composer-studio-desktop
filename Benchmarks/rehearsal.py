"""Generate spoken prompts for StudioLab on macOS. No microphone or external voice."""
from pathlib import Path
import subprocess
import json

root = Path(".build/rehearsal")
root.mkdir(parents=True, exist_ok=True)
script = json.loads(Path(__file__).with_suffix(".json").read_text())
for index, turn in enumerate(script):
    temp = root / f"{index}.aiff"
    target = root / f"{index}.pcm"
    subprocess.run(["say", "-v", turn["voice"], "-r", "176", "-o", str(temp), turn["prompt"]],check=True)
    subprocess.run(["ffmpeg","-v","error","-y","-i",str(temp),"-ac","1","-ar","16000","-f","s16le",str(target)],check=True)
    target.write_bytes(bytes(4800) + target.read_bytes() + bytes(8000))
    assert target.stat().st_size>28000
print(f"{len(script)} synthetic prompts, {sum(p.stat().st_size for p in root.glob('*.pcm'))/32000:.1f} seconds")
