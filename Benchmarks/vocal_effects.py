"""Independent check of rendered vocal effects on development recordings.
Praat reads only the resulting waveform. It is not linked into the product.
"""
from pathlib import Path
from zipfile import ZipFile
from argparse import ArgumentParser

import numpy as np
import parselmouth

parser = ArgumentParser()
parser.add_argument("folder", nargs="?", default="harmony")
parser.add_argument("ids", nargs="*",type=int)
args = parser.parse_args()
root = Path(".build/vocadito")
archive = ZipFile(".build/research/vocadito.zip")
outputs = root / args.folder
print("Praat",parselmouth.PRAAT_VERSION, "via", parselmouth.__version__)
print("Each voice: original RPA, +12 / -12 RPA, within 50 cents on stable source, >5 semitones off on stable source")
data = []
for k in map(int,(root/"development.txt").read_text().split()):
    if args.ids and k not in args.ids:
        continue
    f = f"vocadito_{k}"
    ref = np.loadtxt(archive.open("Annotations/F0/"+f+"_f0.csv"),delimiter=",")
    t, hz = ref[ref[:,1]>0].T
    rates, matched, misses = [], [], []
    for mode, multiplier in [("original",1),("bright",2),("deep",.5)]:
        audio = np.fromfile(outputs/f"{k}-{mode}.f32",dtype=np.float32)
        assert np.isfinite(audio).all()
        contour = parselmouth.Sound(audio,sampling_frequency=48000).to_pitch_ac(
            time_step=.005, pitch_floor=max(35,65*multiplier),
            pitch_ceiling=min(1800,1050*multiplier))
        pt = contour.xs()
        x = contour.selected_array["frequency"]
        pitch = x[np.clip(np.round((t-pt[0])/.005).astype(int),0,len(x)-1)]
        diff = np.abs(1200*np.log2(np.maximum(pitch,.01)/(multiplier*hz)))
        hit = diff < 50
        rates.append(hit.mean())
        if mode == "original":
            stable = hit
        else:
            matched.append(hit[stable].mean())
            misses.append((diff[stable]>500).mean())
    data.append(rates+matched+misses)
    print(k,*np.round(data[-1],4))
print("mean",len(data),*np.round(np.mean(data,axis=0),4))
