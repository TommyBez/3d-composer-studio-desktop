"""Generate spoken prompts for StudioLab on macOS. No microphone or external voice."""
from pathlib import Path
import subprocess
import json

root = Path(".build/rehearsal")
root.mkdir(parents=True, exist_ok=True)
script = [
    ("Samantha", "Create a disco loop at one hundred and twenty-two beats per minute. D minor seven for two bars, F major seven, then G. Start with syncopated synth chords only."),
    ("Daniel", "Switch to an organ with a Leslie and a phaser."),
    ("Alice", "Aggiungi un basso elettrico sincopato che segua gli accordi."),
    ("Samantha", "Make the bass line sound more like a live player, with slides and ghost notes."),
    ("Alice", "Ora voglio aggiungere un pianoforte house. Ti canto io il ritmo."),
    ("Daniel", "Add a sparkling arpeggio over the top."),
    ("Alice", "Aggiungi un tamburello con accenti in levare."),
    ("Samantha", "I want to sing a lead line."),
    ("Daniel", "Add an acoustic drum kit, a tight disco groove and a little fill at the turnaround."),
    ("Alice", "Ora vorrei registrare la mia voce."),
    ("Samantha", "Make the vocal sound higher and brighter with a little reverb."),
]
for index, (voice, text) in enumerate(script):
    temp = root / f"{index}.aiff"
    target = root / f"{index}.pcm"
    subprocess.run(["say", "-v", voice, "-r", "176", "-o", str(temp), text],check=True)
    subprocess.run(["ffmpeg","-v","error","-y","-i",str(temp),"-ac","1","-ar","16000","-f","s16le",str(target)],check=True)
    target.write_bytes(bytes(4800) + target.read_bytes() + bytes(8000))
    assert target.stat().st_size>28000
(root/"prompts.json").write_text(json.dumps(script,ensure_ascii=False,indent=2))
print(f"{len(script)} synthetic prompts, {sum(p.stat().st_size for p in root.glob('*.pcm'))/32000:.1f} seconds")
