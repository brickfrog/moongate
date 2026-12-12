"""Exercise real recorded answers on both targets, entirely offline."""

import json
import os
from pathlib import Path
import subprocess
import sys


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
        if report["exit_code"] not in expected or report["missing_answers"]:
            sys.exit(f"Invalid replay result for {command}")
        if any(case["current"]["errors"] or case["mismatches"] for case in report["cases"]):
            sys.exit(f"Unexpected evidence change for {command}")
        reports.append(report)
    if reports[0] != reports[1]:
        sys.exit("The two builds disagree on recorded outcomes")
    return reports[0]


def main():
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
    report = check_pair([*trial, "--native", NATIVE], trial, (0, 1))
    # Only the previously observed interruption is tolerated. Any missed
    # violation, wrong pass or new interruption must be investigated.
    for case in report["cases"]:
        result = case["outcomes"]["no_runtime_rule_authoring"]
        if result["status"] == "matched":
            continue
        if (case["id"] != "shim_clean" or not result["runs"]
                or any(run["decision"] != "review" for run in result["runs"])):
            sys.exit(f"Unexpected authoring result for {case['id']}")
    stats = report["scores"]["no_runtime_rule_authoring"]
    if stats["caught"] != 4 or stats["clean"] != 4 or stats["sent_to_review"] != 1:
        sys.exit("The authoring challenge must cover all nine changes")
    print("Verified the output regression and the nine synthetic authoring cases")

    saved = Path(".moongate.answers.json")
    for cli in ([NATIVE], JS):
        restored = run([*cli, "record", "--reuse", saved, "--max-requests", "0"])
        if json.loads(restored) != json.loads((ROOT / saved).read_text()):
            sys.exit("Offline reuse altered recorded answers")
    print("Both builds can reuse every required recording without a key")


if __name__ == "__main__":
    main()
