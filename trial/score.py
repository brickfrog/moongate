"""Score the same cases with the release thresholds. No model calls."""
import argparse
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path
from statistics import median


def decide(row, minimum=.9, confidence=.8):
    label = row["label"]
    if (label == "insufficient_evidence" or row["p"][label] < minimum
            or row["confidence"] < confidence):
        return "review"
    return label


def load_data(path):
    cases = json.loads((path / "cases.json").read_text())
    rows = [json.loads(line) for line in (path / "observations.jsonl").read_text().splitlines()]
    observations = {(r["digest"], r["repeat"]): r for r in rows}
    required = {(d, i) for c in cases for d in c["arms"].values() for i in (1, 2, 3)}
    if observations.keys() != required or len(rows) != len(required):
        raise ValueError("Missing or duplicate measurements")
    if len(set(r["model"] for r in rows)) != 1:
        raise ValueError("Mixed model versions")
    return cases, observations


def score(path, detail=False):
    cases, obs = load_data(path)
    result = []
    for case in cases:
        for arm, digest in case["arms"].items():
            for repeat in range(1, 4):
                r = obs[digest, repeat]
                row = {k: case[k] for k in ["group", "case", "expected", "rule"]}
                row.update(arm=arm, digest=digest, repeat=repeat, model=r["model"],
                           label=r["label"], probability=r["p"][r["label"]],
                           confidence=r["confidence"], decision=decide(r), tokens=r["tokens"])
                result.append(row)
    with (path / "decisions.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=result[0].keys())
        writer.writeheader()
        writer.writerows(result)
    total = sum(r["tokens"] for r in obs.values())
    print(path.name, len(obs), "calls,", total, "tokens, $%.6f" % (total*0.042/1e6),
          "median request", median(r["ms"] for r in obs.values()), "ms")
    stats = []
    for group, arm in sorted(set((r["group"], r["arm"]) for r in result)):
        rows = [r for r in result if (r["group"], r["arm"]) == (group, arm)]
        by_case = defaultdict(list)
        for r in rows:
            by_case[r["case"]].append(r)
        def flips(field):
            return sum(len(set(r[field] for r in rr)) > 1 for rr in by_case.values())
        if detail:
            for name, rr in by_case.items():
                print(name, arm, rr[0]["expected"][0],
                      *[r["decision"][0]+"/"+r["label"][0]+"%.2f" % r["probability"] for r in rr])
        summaries = []
        for repeat in range(1, 4):
            once = [r for r in rows if r["repeat"] == repeat]
            counts = Counter((r["expected"][0], r["decision"][0]) for r in once)
            wrong = sum(r["decision"] in ("compliant", "violation") and
                        r["decision"] != r["expected"] for r in once)
            summary = dict(group=group, arm=arm, repeat=repeat, n=len(once),
                           direct=counts["v", "v"], missed=counts["v", "c"],
                           positive_review=counts["v", "r"], clean=counts["c", "c"],
                           false_alarm=counts["c", "v"], clean_review=counts["c", "r"],
                           ambiguous_review=counts["i", "r"], ambiguous_pass=counts["i", "c"],
                           ambiguous_alarm=counts["i", "v"], wrong=wrong, raw=sum(r["label"] == r["expected"] for r in once),
                           raw_abstain=sum(r["label"] == "insufficient_evidence" for r in once),
                           tokens=sum(r["tokens"] for r in once),
                           flips=flips("decision"), label_flips=flips("label"))
            if group in ("paired", "compact"):
                pairs = defaultdict(list)
                for r in once:
                    pairs[r["case"].rsplit("-", 1)[0]].append(r)
                assert all(len(p) == 2 for p in pairs.values())
                for field in ["label", "decision"]:
                    summary["pairs_"+field] = sum(all(r[field] == r["expected"] for r in rr)
                                                  for rr in pairs.values())
            summaries.append(summary)
            stats.append(summary)
        print(group, arm, "n", len(by_case), "decision flips", flips("decision"),
              "label flips", flips("label"))
        for s in summaries:
            print(" ", " ".join(f"{k}={s[k]}" for k in ("direct", "missed", "clean",
                  "false_alarm", "raw", "raw_abstain", "pairs_decision", "pairs_label", "tokens")
                  if k in s))
    (path / "summary.json").write_text(json.dumps(stats, indent=2)+"\n")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("path", type=Path)
    p.add_argument("--detail", action="store_true")
    score(**vars(p.parse_args()))
