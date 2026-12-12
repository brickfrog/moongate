"""Exercise real recorded answers on both targets, entirely offline."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "_build/native/release/build/cmd/moongate/moongate.exe"
JS = ["node", ROOT / "dist/moongate.js"]
ENV = {k: v for k, v in os.environ.items() if not k.startswith(("TYPESAFE_", "INPUT_"))}


def run(command, expected=(0,)):
    proc = subprocess.run(command, cwd=ROOT, env=ENV, capture_output=True, text=True)
    if proc.returncode not in expected:
        sys.exit(f"{command} exited {proc.returncode}\n{proc.stdout}\n{proc.stderr}")
    return proc.stdout


def check_pair(native, javascript, expected):
    reports = []
    for command in (native, javascript):
        report = json.loads(run([*command, "--format", "json"], expected))
        if (report["exit_code"] not in expected or report["missing_answers"]
                or report["policy_mismatches"] or report["errors"]):
            sys.exit(f"Invalid replay result for {command}")
        if any(case["current"]["errors"] or case["mismatches"] for case in report["cases"]):
            sys.exit(f"Unexpected evidence change for {command}")
        reports.append(report)
    if reports[0] != reports[1]:
        sys.exit("The two builds disagree on recorded outcomes")
    return reports[0]


def check_repository_scope():
    # The old PRs predate white-box tests. Recreate the mix of files that
    # exposed this gap, without relying on a branch surviving a squash merge.
    selected = {"dist/index.js", "src/runner/digest.mbt"}
    excluded = {"dist/moongate.js", "src/runner/digest_test.mbt",
                "src/runner/digest_wbtest.mbt", "src/cmd/itest/main.mbt"}
    with tempfile.TemporaryDirectory() as directory:
        env = {"PATH": ENV["PATH"], "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}

        def git(*args):
            subprocess.run(["git", "-c", "user.name=CI", "-c", "user.email=ci@example.invalid",
                            *args], env=env, cwd=directory, check=True)

        git("init", "-q", "-b", "main")
        git("commit", "-q", "--allow-empty", "-m", "base")
        for name in selected | excluded:
            path = Path(directory) / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(f"// {name}\n")
        git("add", ".")
        git("commit", "-q", "-m", "add runner and tests")
        for cli in ([NATIVE], JS):
            command = [*cli, "plan", "--config", ROOT / ".moongate.json",
                       "--base", "HEAD^", "--format", "json"]
            plan = json.loads(subprocess.check_output(command, cwd=directory, env=env))
            rule = next(r for r in plan["rules"] if r["id"] == "no_runtime_rule_authoring")
            if set(rule["paths"]) != selected or rule["context"] or rule["status"] != "ready":
                sys.exit(f"Unexpected scope for the runner and its tests: {rule}")
    print("Both builds selected runner code and excluded test files and the generated bundle")


def check_active_policy(command, referrals, known_reviews):
    # Always score the policy being proposed. The historical experiment
    # below deliberately freezes its cutoffs and can't test edits to them.
    active = [*command, "--config", ROOT / ".moongate.json"]
    report = check_pair([*active, "--native", NATIVE], active, (0, 1))
    rule = "no_runtime_rule_authoring"
    stats = report["scores"][rule]
    if (stats["caught"] != 4 or stats["clean"] != 4 or stats["sent_to_review"] != referrals
            or stats["scored"] != 8 + referrals or stats["unscored"]):
        sys.exit(f"Lost coverage on the authoring challenge: {stats}")
    for case in report["cases"]:
        result = case["outcomes"][rule]
        if len(result["runs"]) != 3:
            sys.exit(f"Expected three original observations for {case['id']}")
        for index, row in enumerate(result["runs"], 1):
            if row["decision"] == result["expected"]:
                continue
            # Keep the human label intact. Only known interruptions are
            # allowed, and only in the runs where they actually occurred.
            if (result["expected"] != "compliant" or row["decision"] != "review"
                    or (case["id"], index) not in known_reviews):
                sys.exit(f"Policy regression on {case['id']} run {index}: {row['decision']}")
            print(f"Known clean interruption on {case['id']} run {index}")
    print(f"Verified the repository policy on {stats['scored']} constructed changes")


def main():
    check_repository_scope()
    example = Path("examples/drain-output")
    args = [
        "replay", "--config", example / "policy.json",
        "--cases", example / "cases.json", "--answers", example / "answers.json",
    ]
    demo = check_pair([NATIVE, *args], [*JS, *args], (1,))
    bug, fix = [row["outcomes"]["drain_output"] for row in demo["cases"]]
    if ([run["decision"] for run in bug["runs"]] != ["review", "review", "violation"]
            or not bug["unstable"] or fix["status"] != "matched"):
        sys.exit("The output-draining example should expose an unstable decision")

    trial = [sys.executable, "-B", "examples/authoring/run.py"]
    check_active_policy(trial, 1, {("shim_clean", i) for i in (1, 2, 3)})
    held_out = [*trial, "--holdout"]
    check_active_policy(held_out, 4, {("publisher_compliant", 3)})
    comparison = check_pair([*held_out, "--native", NATIVE], held_out, (0,))
    if comparison["changed_cases"] or comparison["outcome_comparison"] != {
        "compared": 12, "improved": 1, "regressed": 0, "unscored": 0,
    }:
        sys.exit("The held-out trial should change one decision on identical requests")
    if comparison["run_comparison"] != {
        "compared": 36, "changed": 1, "improved": 1, "regressed": 0,
    }:
        sys.exit("Only one of the 36 individual decisions should change")
    for key in ("scores", "previous_scores"):
        stats = comparison[key]["no_runtime_rule_authoring"]
        if stats["runs"] != 36 or stats["caught"] != 4 or stats["sent_to_review"] != 4:
            sys.exit("Lost a held-out observation, catch or referral")
    print("Reproduced both cutoff settings on 12 held-out changes in the trial")

    markdown = [*held_out, "--format", "markdown"]
    page = run(markdown)
    if (page != run([*markdown, "--native", NATIVE])
            or "publisher_compliant / no_runtime_rule_authoring run 3: review -> compliant"
            not in page.partition("<details>")[0]
            or "**1 improved**" not in page):
        sys.exit("The Markdown comparison should lead with the changed decision on both targets")

    saved = Path(".moongate.answers.json")
    for cli in ([NATIVE], JS):
        restored = run([*cli, "record", "--reuse", saved, "--max-requests", "0"])
        if json.loads(restored) != json.loads((ROOT / saved).read_text()):
            sys.exit("Offline reuse altered recorded answers")
    print("Both builds can reuse every required recording without a key")


if __name__ == "__main__":
    main()
