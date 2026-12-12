"""Play logged, sanitized Jev answers back through the actual bundled adjudicator."""
import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from prepare import ENV, ROOT, Panel, history
from paired import paired
from followup import followup
from score import load_data, decide

PRELOAD = r"""
const { createHash } = require("node:crypto");
let called = false;
globalThis.fetch = async (url, { body }) => {
  const digest = createHash("sha256").update(body).digest("hex");
  if (called || digest !== process.env.EXPECTED || !url.startsWith("http://127.0.0.1:1/")) {
    throw new Error("Unexpected request in offline replay");
  }
  called = true;
  return new Response(process.env.ANSWER);
};
"""


class Replay(Panel):
    def __init__(self, path, directory):
        self.logged, self.observed = load_data(path)
        super().__init__(next(iter(self.observed.values()))["model"], directory)
        self.stub = directory / "offline.cjs"
        self.stub.write_text(PRELOAD)
        self.checked = self.skipped = 0

    def add(self, group, name, truth, rule, base, head, repo=ROOT, required=()):
        super().add(group, name, truth, rule, base, head, repo, required)
        case = self.cases[-1]
        args = ["node", "--require", self.stub, ROOT / "dist/moongate.js", "check",
                "--base", base, "--head", head, "--config", self.config, "--format", "json"]
        env = {**ENV, "TYPESAFE_API_KEY": "fixture", "TYPESAFE_BASE_URL": "http://127.0.0.1:1"}
        for repeat in (1, 2, 3) if case["arms"] else [0]:
            if repeat:
                digest = case["arms"]["moongate"]
                row = self.observed[digest, repeat]
                expected = decide(row)
                answer = dict(type="choice", choice=row["label"], probabilities=row["p"],
                              confidence=row["confidence"])
                payload = dict(model=row["model"], answers={rule["id"]: answer},
                               usage={"input_tokens": row["tokens"]})
                env.update(EXPECTED=digest, ANSWER=json.dumps(payload))
                self.checked += 1
            else:
                expected = "not_applicable"
                self.skipped += 1
            r = subprocess.run(args, cwd=repo, capture_output=True, env=env)
            if r.returncode:
                raise ValueError((group, name, r.returncode, r.stdout[:300], r.stderr[:300]))
            report = json.loads(r.stdout)
            result, = report["results"]
            if (result["status"] != expected or report["errors"] or result["paths"] != case["paths"]
                    or (repeat and (result["model"] != self.model or result["answer"]["choice"] != row["label"]))):
                raise ValueError((group, name, expected, result["status"]))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("stage", choices=["history", "paired", "followup"])
    ap.add_argument("path", type=Path)
    args = ap.parse_args()
    with TemporaryDirectory() as temp:
        directory = Path(temp)
        panel = Replay(args.path, directory)
        if args.stage == "history":
            history(panel)
        elif args.stage == "paired":
            paired(panel, directory)
        else:
            followup(panel, directory)
        if panel.logged != panel.cases:
            raise ValueError("Case manifest changed")
        print(args.path.name, panel.checked, "decisions matched,", panel.skipped, "skips matched")
