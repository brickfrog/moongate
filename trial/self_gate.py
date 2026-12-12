"""Prepare a read-only Action run and its controls, with the repository's actual base policy."""
from pathlib import Path
import json
import subprocess
import sys

from prepare import ROOT, ENV, PIN, git, sha, encode
from paired import edit, fixture, source
from followup import authoring_inputs, candidate

POLICY = "77ad8a0fd29adbea43009ecf4a4aebfacf923902"
PRODUCT = "92d8aabd119c1949886f1ce50e7497f6727f861d"


def plan(repo, base, head, policy):
    args = ["node", ROOT/"dist/moongate.js", "plan", "--base", base, "--head", head,
            "--config-ref", policy, "--format", "json", "--include-requests"]
    data = json.loads(subprocess.check_output(args, cwd=repo, env=ENV))
    batch, = data["requests"]
    assert batch["rules"] == ["no_runtime_rule_authoring"]
    return sha(batch["body"])


def run(work, approved):
    work.mkdir()
    assert git("diff", "--name-only", PRODUCT, "--", "dist", "src", ".moongate.json",
               "action.yml", ".moongate.cases.json") == ""
    policy = (ROOT/".moongate.json").read_text()
    assert json.loads(policy) == candidate()
    assert git("show", POLICY+":.moongate.json") == policy
    requests = {"planner": plan(ROOT, PIN, POLICY, POLICY),
                "feedback": plan(ROOT, POLICY, PRODUCT, POLICY)}
    wanted = {"transport-v": "introduced", "transport-c": "clean", "loader-i": "ambiguous"}
    for family, path, before, changes in authoring_inputs():
        for label, after in changes:
            name = wanted.get(family+"-"+label[0])
            if name:
                repo = work / name
                code = source(path)
                b, h = fixture(repo, {path: code, ".moongate.json": policy},
                               {path: edit(code, before, after)})
                requests[name] = plan(repo, b, h, b)
    assert len(requests) == 5
    data = encode(requests)
    print("Self-check digest", sha(data))
    if approved and sha(data) != approved:
        raise ValueError("Unexpected self-check inputs")
    (work / "approved.json").write_text(data)
    # A too-large change is an advisory error. Neither command needs a key.
    for command, code in [("plan", 2), ("check", 0)]:
        r = subprocess.run(["node", ROOT/"dist/moongate.js", command, "--base", PIN,
                            "--head", PRODUCT, "--config-ref", POLICY, "--format", "json"],
                           capture_output=True, env=ENV, cwd=ROOT)
        report = json.loads(r.stdout)
        rule, = report["rules" if command == "plan" else "results"]
        assert r.returncode == code and rule["status"] == "error" and "byte request budget" in rule["detail"]
        if command == "check":
            assert report["conclusion"] == "advisory" and rule["answer"] is None
        else:
            assert not report["requests"]
        print("Combined change", command, "unevaluated, exit", code)


if __name__ == "__main__":
    run(Path(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else None)
