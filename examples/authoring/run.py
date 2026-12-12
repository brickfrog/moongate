"""Replay the authoring trial in a throwaway Git repository, with no network."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SOURCE = "f5366d9a422ae1fca1fbb45cfa9d2fd247383006"
ENV = {
    "PATH": os.environ["PATH"],
    "GIT_CONFIG_GLOBAL": os.devnull,
    "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_NO_REPLACE_OBJECTS": "1",
}
for role in ("GIT_AUTHOR_", "GIT_COMMITTER_"):
    ENV.update({
        role + "NAME": "CI",
        role + "EMAIL": "ci@example.invalid",
        role + "DATE": "2026-01-01T00:00:00+0000",
    })


def git(repo, *args, data=None):
    return subprocess.check_output(
        ["git", *args], cwd=repo, env=ENV, input=data, encoding="utf-8"
    )


def snapshot(repo, path, text, parent=None):
    # Write only Git objects and the temporary index. These snippets are data.
    blob = git(repo, "hash-object", "-w", "--stdin", data=text).strip()
    git(repo, "read-tree", "--empty")
    git(repo, "update-index", "--add", "--cacheinfo", f"100644,{blob},{path}")
    tree = git(repo, "write-tree").strip()
    parents = ["-p", parent] if parent else []
    return git(repo, "commit-tree", tree, *parents, data="Update\n").strip()


def prepare(repo, fixtures=HERE):
    git(repo, "init", "-q", "--object-format=sha1", "-b", "main")
    files = json.loads((fixtures / "changes.json").read_text())
    pairs = {}
    for path, edits in files.items():
        original = git(ROOT, "show", f"{SOURCE}:{path}")
        base = snapshot(repo, path, original)
        old = "\n".join(edits["before"])
        if original.count(old) != 1:
            raise ValueError(f"Expected one match for {path}")
        for name, lines in edits["after"].items():
            change = original.replace(old, "\n".join(lines))
            pairs[name] = base, snapshot(repo, path, change, base)
    cases = json.loads((fixtures / "cases.json").read_text())["cases"]
    if pairs != {item["id"]: (item["base"], item["head"]) for item in cases}:
        raise ValueError("Generated commits differ from the reviewed cases")


def experiment_policy(directory, name, probability, confidence):
    # Preserve the two pairs fixed before observing the held-out data. Only
    # this throwaway policy copy changes. The repository remains untouched.
    policy = json.loads((ROOT / ".moongate.json").read_text())
    for rule in policy["rules"]:
        if rule["id"] == "no_runtime_rule_authoring":
            rule["thresholds"] = {
                "min_probability": probability,
                "min_confidence": confidence,
            }
    path = Path(directory) / name
    path.write_text(json.dumps(policy))
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--format", choices=("text", "json", "markdown"), default="text")
    parser.add_argument("--config", type=Path, help="Override the candidate policy")
    parser.add_argument("--holdout", action="store_true",
                        help="Compare both predetermined thresholds on 12 fresh cases")
    parser.add_argument("--native", type=Path, help="Path to a native Moongate binary")
    options = parser.parse_args()
    cli = [options.native.resolve()] if options.native else ["node", ROOT / "dist/moongate.js"]
    with tempfile.TemporaryDirectory() as directory:
        fixtures = HERE / "holdout" if options.holdout else HERE
        prepare(directory, fixtures)
        comparison = []
        candidate = options.config
        if options.holdout:
            baseline = experiment_policy(directory, "baseline.json", 0.90, 0.80)
            comparison = ["--baseline", baseline]
            candidate = candidate or experiment_policy(directory, "candidate.json", 0.78, 0.67)
        candidate = candidate or ROOT / ".moongate.json"
        return subprocess.run([
            *cli, "replay", "--format", options.format,
            "--config", candidate.resolve(), *comparison, "--require-expectations",
            "--cases", fixtures / "cases.json", "--answers", fixtures / "answers.json",
        ], cwd=directory, env=ENV).returncode


if __name__ == "__main__":
    raise SystemExit(main())
