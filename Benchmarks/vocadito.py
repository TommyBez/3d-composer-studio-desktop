"""Evaluate Orbita on vocadito (Bittner et al., 2021), CC BY 4.0.
https://doi.org/10.5281/zenodo.5578807 · official archive, unmodified audio.
No singing or annotations are redistributed. Only aggregate metrics leave .build.
"""

import argparse
import csv
import hashlib
from pathlib import Path
import zipfile

import mir_eval
import numpy as np


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("step", choices=("prepare", "score"))
parser.add_argument("--split", choices=("development", "test", "all"), default="development")
parser.add_argument("--predictions", type=Path, default=Path(".build/vocadito/predicted"))
parser.add_argument("--detail", action="store_true")
args = parser.parse_args()
root = Path(".build/vocadito")
if args.step == "prepare":
    path = Path(".build/research/vocadito.zip")
    expected = "e0d6b99d3f9c594afe5ae5c4d7bdacebe569e53b809e90b89d1c771c4f9990e3"
    if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        raise SystemExit("Obtain vocadito.zip from https://zenodo.org/records/5578807")
    root.mkdir(exist_ok=True, parents=True)
    with zipfile.ZipFile(path) as archive:
        archive.extract("vocadito_metadata.csv", root)
        for i in range(1, 41):
            archive.extract(f"Audio/vocadito_{i}.wav", root)
            for reference in ("A1", "A2"):
                archive.extract(f"Annotations/Notes/vocadito_{i}_notes{reference}.csv", root)

meta = list(csv.DictReader((root / "vocadito_metadata.csv").open()))
# Split by singer before tuning. No singer appears on both sides.
split = {"development": [], "test": [], "all": []}
for row in meta:
    index = int(row["track_id"])
    split["all"].append(index)
    group = "development" if int(row["singer_id"][1:]) % 2 else "test"
    split[group].append(index)
if args.step == "prepare":
    for group, items in split.items():
        (root / f"{group}.txt").write_text(" ".join(map(str, items)))
        print(group, len(items))
    raise SystemExit()


def read(path, prediction=False):
    onset, note, duration = np.loadtxt(path, delimiter=",", ndmin=2).T
    intervals = np.column_stack((onset, onset + duration))
    if prediction:
        note = 440 * np.exp2((note - 69) / 12)
    return intervals, note


def accuracy(reference, estimate):
    def score(pitch=50, offset=None):
        p, r, f, _ = mir_eval.transcription.precision_recall_f1_overlap(
            *reference, *estimate, pitch_tolerance=pitch, offset_ratio=offset)
        return p, r, f

    precision, recall, onset = score()
    return [precision, recall, onset, score(offset=0.2)[2], score(pitch=1e5)[2]]


print("split", args.split, "n", len(split[args.split]), "mir_eval", mir_eval.__version__)
print("label notes precision recall F-onset-pitch F-with-offset F-onset-only")
for label in ("human-A1-vs-A2", "raw", "notes"):
    records = []
    for i in split[args.split]:
        references = [read(root / f"Annotations/Notes/vocadito_{i}_notes{s}.csv") for s in ("A1", "A2")]
        if label == "human-A1-vs-A2":
            estimate = references[0]
            references = [references[1]]
        else:
            estimate = read(args.predictions / f"vocadito_{i}_{label}.csv", prediction=True)
        results = [accuracy(ref, estimate) for ref in references]
        average = np.mean(results, axis=0)
        if args.detail:
            print(i, label, len(estimate[0]), np.mean([len(r[0]) for r in references]), *np.round(average, 3))
        records.append([len(estimate[0]), *average])
    print(label, *np.round(np.mean(records, axis=0), 4))
