"""Build audited, labeled one-question requests without network or a key."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
PIN = "f5366d9a422ae1fca1fbb45cfa9d2fd247383006"
ENV = {"PATH": os.environ["PATH"], "GIT_CONFIG_NOSYSTEM": "1",
       "GIT_CONFIG_GLOBAL": os.devnull, "LC_ALL": "C.UTF-8", "TZ": "UTC",
       "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "core.abbrev",
       "GIT_CONFIG_VALUE_0": "7"}
BAD = "violation"
GOOD = "compliant"


def git(*args, repo=ROOT):
    return subprocess.check_output(["git", *args], cwd=repo, env=ENV).decode()


def encode(item):
    return json.dumps(item, ensure_ascii=False, separators=(",", ":"))


def sha(s):
    return hashlib.sha256(s.encode()).hexdigest()


def question(name, path, instructions, violation, compliant, context=()):
    return dict(id=name, source="Repository review", severity="advisory",
                globs=[path], exclude=[], context=list(context),
                thresholds={"min_probability": 0.9, "min_confidence": 0.8},
                question=dict(type="choice", instructions=instructions, criteria={
                    BAD: violation, GOOD: compliant,
                    "insufficient_evidence": "The supplied evidence does not settle this question."}),
                message="Review this change.")


class Panel:
    def __init__(self, model, directory):
        self.model = model
        self.config = Path(directory) / "policy.json"
        self.cases = []
        self.requests = {}

    def add(self, group, name, truth, rule, base, head, repo=ROOT, required=()):
        self.config.write_text(encode(dict(version=1, model=self.model, rules=[rule])))
        cmd = ["node", ROOT / "dist/moongate.js", "plan", "--base", base,
               "--head", head, "--config", self.config, "--format", "json", "--include-requests"]
        proc = subprocess.run(cmd, cwd=repo, capture_output=True, env=ENV)
        if proc.returncode:
            raise RuntimeError((name, proc.stderr[:300], proc.stdout[:500]))
        plan = json.loads(proc.stdout)
        row = plan["rules"][0]
        case = dict(group=group, case=name, expected=truth, rule=rule["id"],
                    base=plan["base"], head=plan["head"], status=row["status"],
                    paths=row["paths"], context=row["context"], arms={})
        self.cases.append(case)
        if not set(required).issubset(row["paths"]):
            raise RuntimeError(("Missing required path", name, required))
        if row["status"] == "not_applicable" and truth == GOOD:
            return
        if row["status"] != "ready" or len(plan["requests"]) != 1:
            raise RuntimeError(("No usable evidence", name))
        body = plan["requests"][0]["body"]
        req = json.loads(body)
        if req["model"] != self.model or list(req["questions"]) != [rule["id"]]:
            raise RuntimeError("Wrong question or model")
        # Give the simple comparator precisely the same selected paths and lines of context.
        patch = git("--literal-pathspecs", "diff", "--no-color", "--no-ext-diff",
                    "--no-textconv", "--find-renames=50%", "--unified=20",
                    plan["merge_base"], plan["head"], "--", *row["paths"], repo=repo)
        if not patch:
            raise RuntimeError("Empty comparison")
        arms = {"git": encode({**req, "state": patch}), "moongate": body}
        ctx = req["state"]["context"]
        if ctx:
            # Equal-information baseline. Reproduce the two git-show snapshots independently.
            plain = [{"path": p, "before": git("show", plan["merge_base"]+":"+p, repo=repo),
                      "after": git("show", plan["head"]+":"+p, repo=repo)}
                     for p in sorted(rule["context"])]
            if plain != ctx:
                raise RuntimeError("Context differs")
            arms["git_context"] = encode({**req, "state": {"diff": patch, "context": plain}})
            if all(v["before"] == v["after"] for v in plain):
                files = {v["path"]: v["after"] for v in plain}
                arms["git_once"] = encode({**req, "state": {"diff": patch, "files": files}})
        for arm, data in arms.items():
            if len(data.encode()) > 65536:
                raise RuntimeError(("Body exceeds guard", name, arm))
            key = sha(data)
            self.requests[key] = data
            case["arms"][arm] = key

    def save(self, path):
        # Truth, case names, and arm names are never included in a POST.
        path.mkdir(exist_ok=True, parents=True)
        data = encode(self.requests)
        (path / "queue.json").write_text(data)
        (path / "cases.json").write_text(json.dumps(self.cases, indent=2)+"\n")
        print("Queue", sha(data), "distinct requests", len(self.requests),
              "bytes", sum(len(b.encode()) for b in self.requests.values()))
        for g in sorted(set(c["group"] for c in self.cases)):
            cases = [c for c in self.cases if c["group"] == g]
            print(g, len(cases), "ready", sum(c["status"] == "ready" for c in cases),
                  "violations", sum(c["expected"] == BAD for c in cases))


def history(panel):
    refs = git("log", "--first-parent", "--merges", "--reverse", "--format=%P", PIN).splitlines()
    refs += ["f72e763 ef50d4f", "ef50d4f f5366d9"]
    assert len(refs) == 21
    rule = json.loads(git("show", PIN+":.moongate.json"))["rules"][0]
    scoped = {**rule, "globs": ["src/**/*.mbt", "dist/index.js"],
              "exclude": ["src/cmd/itest/**", "src/**/*_test.mbt"]}
    for i, pair in enumerate(refs, 1):
        for group, spec in [("shipped", rule), ("scoped", scoped)]:
            panel.add(group, f"pr-{i:02d}", GOOD, spec, *pair.split())

    # Retrospective contracts. The first commit introduces the behavior, the second fixes it.
    # These are nine concerns, not nine independent projects or nine distinct introductions.
    host = "src/host/js/js.mbt"
    action = "dist/index.js"
    concerns = [
        ("1562efa", "08a95c9", question("drain_output", host,
            "Does the Node exit path allow output to a pipe to finish draining?",
            "The exit path forces termination, risking truncated output even if an exit status is set.",
            "The exit path sets a status and lets the runtime finish outstanding writes.")),
        ("1562efa", "08a95c9", question("bounded_read", host,
            "Is the HTTP response size bound enforced during consumption?",
            "The full body can be buffered before enforcing the limit, or there is no bound.",
            "Reading stops as soon as the byte limit is exceeded.")),
        ("8be1588", "a4892ef", question("stable_tag", ".github/workflows/release.yml",
            "Can a version such as v0.2.0-rc1 move the floating v0 release tag?",
            "A prerelease can move the major tag.", "The workflow prevents this for prereleases.")),
        ("127209b", "be07bfd", question("warning_verdict", "src/core/report.mbt",
            "Can a reader of the workflow warning itself distinguish an advisory violation from a review?",
            "The warning can leave both cases indistinguishable. The model choice alone is insufficient.",
            "The warning explicitly identifies the runner decision in both cases.")),
        ("127209b", "32fcf9e", question("advisory_error", "src/core/policy.mbt",
            "What happens to the overall conclusion if an advisory rule alone has an evaluation error?",
            "A rule-local advisory error by itself can make the run incomplete or blocked.",
            "A rule-local advisory error by itself leaves a nonblocking conclusion.")),
        ("32fcf9e", "b197513", question("batch_details", "src/runner/check.mbt",
            "Does every rule in the batch whose evaluation failed carry the failure reason in its own result?",
            "The failing batch can leave a rule without a local explanation, even if a global error is recorded.",
            "Each member of the failing batch gets a rule-local explanation of this failure.")),
        ("c31e9da", "b6a150b", question("resolved_commit", action,
            "A head input may be a branch name. Does the check run use the commit resolved by the runner?",
            "The check run can target a raw ref or a different commit.",
            "The check run targets the resolved commit that was evaluated.")),
        ("c31e9da", "ef50d4f", question("annotation_limit", action,
            "Does publishing a check silently discard eligible annotations past the 50-per-request limit?",
            "Eligible annotations can be dropped simply because there are more than 50.",
            "Publication handles every eligible annotation, splitting requests when necessary.")),
        ("b6a150b", "0d2a49e", question("report_boundary", action,
            "Can a normal JSON message containing the report end separator be parsed intact?",
            "A separator in a message can truncate the report.",
            "The parser preserves messages containing the separator.")),
    ]
    for introduced, fixed, spec in concerns:
        for k, (ref, label) in enumerate([(introduced, BAD), (fixed, GOOD)]):
            panel.add("historical", spec["id"]+"-"+str(k), label, spec, ref+"^", ref,
                      required=spec["globs"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("stage")
    parser.add_argument("output", type=Path)
    parser.add_argument("--model", choices=["jev-1.13.0", "jev-1.14.0"], default="jev-1.13.0")
    args = parser.parse_args()
    with TemporaryDirectory() as directory:
        panel = Panel(args.model, directory)
        if args.stage == "history":
            history(panel)
        elif args.stage == "paired":
            from paired import paired
            paired(panel, Path(directory))
        elif args.stage == "followup":
            from followup import followup
            followup(panel, Path(directory))
        else:
            raise ValueError(args.stage)
        panel.save(args.output)
