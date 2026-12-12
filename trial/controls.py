"""Try common policy regressions against the saved coverage without calling Jev."""
from copy import deepcopy
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from prepare import ROOT, ENV, git


def independent_paths(cases):
    # Enumerate the product source packages independently of the config glob.
    # Keep the explicit Action entry point, remove tests and generated output.
    for case in cases:
        names = git("diff", "--no-renames", "--name-only", "-z",
                    case["base"]+"..."+case["head"]).split("\0")
        desired = []
        for path in names:
            f = Path(path)
            if f.name.endswith("_test.mbt"):
                continue
            if path == "dist/index.js" or (f.suffix == ".mbt" and str(f.parent) in {
                    "src/cli", "src/cmd/moongate", "src/cmd/moongate-js", "src/core",
                    "src/runner", "src/host", "src/host/js", "src/host/native"}):
                desired.append(path)
        saved = case["expect"].get("no_runtime_rule_authoring", {})
        assert sorted(desired) == sorted(saved.get("paths", [])), case["id"]


def try_changes():
    cases = json.loads((ROOT/".moongate.cases.json").read_text())["cases"]
    independent_paths(cases)
    policy = json.loads((ROOT/".moongate.json").read_text())
    cases_to_try = [
        ("candidate", {}, 0),
        ("lose entry point", {"globs": ["src/**/*.mbt"]}, 1),
        ("include tests", {"exclude": []}, 1),
        ("send the action manifest", {"context": ["action.yml"]}, 1),
        ("require a later README", {"context": ["README.md"]}, 2),
        ("no rule matches", {"globs": ["missing/*.py"]}, 1),
        ("missing companion", {"context": ["never-existed.md"]}, 2),
        ("threshold only", {"thresholds": {"min_probability": .6, "min_confidence": .2}}, 0),
        ("block instead of warn", {"severity": "blocking"}, 0),
    ]
    results = []
    with TemporaryDirectory() as scratch:
        config = Path(scratch) / "sample.json"
        for name, overrides, expected in cases_to_try:
            subject = deepcopy(policy)
            subject["rules"][0].update(overrides)
            config.write_text(json.dumps(subject))
            p = subprocess.run(["node", ROOT/"dist/moongate.js", "replay", "--config", config,
                                "--format", "json"], cwd=ROOT, env=ENV, capture_output=True)
            result = json.loads(p.stdout)
            assert "current" in result, (name, result.get("errors"))
            out = dict(change=name, exit_code=p.returncode, **result["current"],
                       mismatch_ids=[r["id"] for r in result["cases"] if r["mismatches"]])
            results.append(out)
            assert p.returncode == expected, out
    return results


if __name__ == "__main__":
    print(json.dumps(try_changes(), indent=2))
