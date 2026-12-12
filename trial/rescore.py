"""Recreate all historical and synthetic panels and score the saved observations offline."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
import sys

from prepare import ENV, ROOT
from score import score

PANELS = {
    "history": ("history", "jev-1.13.0", "13224328eb43c47d292d5d3e605c3304a629074bae8fc8851df76cdfc4bb2a95"),
    "paired": ("paired", "jev-1.13.0", "16a5eed75e57c3a5913b3a34e1966b46c6ae0dc3fef942ee8e7979d6cab6b133"),
    "paired14": ("paired", "jev-1.14.0", "1bc8b7c80d021db6f638589502cbbca7d678419ce1a2a63b0a8e3504392a4dde"),
    "followup": ("followup", "jev-1.13.0", "3a3a0d49cf3d638b81e363f13e10b86c92d07b3d856ff24c1841320bc5646f6d"),
}


def rescore(output, panel):
    stage, model, digest = PANELS[panel]
    dest = output / panel
    dest.mkdir(parents=True)
    with TemporaryDirectory() as tmp:
        subprocess.run([sys.executable, "-B", ROOT/"trial/prepare.py", stage, tmp, "--model", model],
                       cwd=ROOT, env=ENV, check=True)
        queue = (Path(tmp)/"queue.json").read_bytes()
        if hashlib.sha256(queue).hexdigest() != digest:
            raise ValueError("Request bytes changed. Use the frozen runner and full Git history.")
        (dest/"cases.json").write_bytes((Path(tmp)/"cases.json").read_bytes())
    with (ROOT/"trial/observations.csv").open() as log, (dest/"observations.jsonl").open("w") as f:
        for row in csv.DictReader(log):
            if row["panel"] != panel:
                continue
            p = {label: float(row[label]) for label in ["violation", "compliant", "insufficient_evidence"]}
            sample = dict(digest=row["digest"], model=model, label=row["label"], p=p,
                          confidence=float(row["confidence"]))
            for field in ["tokens", "attempt", "repeat", "ms"]:
                sample[field] = int(row[field])
            if abs(sum(p.values())-1) > 0.001 or p[sample["label"]] != max(p.values()):
                raise ValueError("Corrupt observation")
            print(json.dumps(sample, separators=(",", ":")), file=f)
    score(dest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--panel", choices=PANELS)
    args = parser.parse_args()
    for name in ([args.panel] if args.panel else PANELS):
        rescore(args.output, name)
