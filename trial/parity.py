"""Compare payloads and Git invocations against the pinned release. No network."""
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from prepare import ROOT, PIN, ENV, git, sha

PRELOAD = """
const { createHash } = require("node:crypto");
const cp = require("node:child_process");
const execFile = cp.execFile;
let count = 0;
cp.execFile = function(file, ...args) {
  if (file === "git") count++;
  return execFile.call(this, file, ...args);
};
global.fetch = async (_, {body}) => {
  const {model, questions} = JSON.parse(body);
  console.error(JSON.stringify({
    calls: count,
    hash: createHash("sha256").update(body).digest("hex"),
    bytes: Buffer.byteLength(body)
  }));
  const answer = {type:"choice", choice:"compliant", confidence:1,
    probabilities:{violation:0, compliant:1, insufficient_evidence:0}};
  const answers = Object.fromEntries(Object.keys(questions).map(k => [k, answer]));
  return new Response(JSON.stringify({model, answers, usage:{input_tokens:0}}));
};
"""


def invoke(cmd, env):
    r = subprocess.run(cmd, env=env, cwd=ROOT, text=True, capture_output=True, check=True)
    return json.loads(r.stdout), [json.loads(s) for s in r.stderr.splitlines() if s.startswith('{')]


def compare(tmp, base, head, policy):
    args = ["--base", base, "--head", head, "--config", policy, "--format", "json"]
    env = dict(ENV, TYPESAFE_API_KEY="fixture", TYPESAFE_BASE_URL="http://127.0.0.1:1",
               NODE_OPTIONS="--require="+str(tmp/"capture.cjs"))
    js = ["node", ROOT/"dist/moongate.js"]
    native = ROOT/"_build/native/release/build/cmd/moongate/moongate.exe"
    old, a = invoke(["node", tmp/"original.cjs", "check", *args], env)
    new, b = invoke([*js, "check", *args], env)
    assert old == new
    hashes = [r["hash"] for r in a]
    assert hashes == [r["hash"] for r in b]
    cli = ["plan", *args, "--include-requests"]
    planned, _ = invoke([*js, *cli], ENV)
    compiled, _ = invoke([native, *cli], ENV)
    assert compiled == planned
    assert hashes == [sha(r["body"]) for r in planned["requests"]]
    assert all(r["bytes"] == len(r["body"].encode()) for r in planned["requests"])
    return a, b


def run(tmp):
    (tmp/"capture.cjs").write_text(PRELOAD)
    (tmp/"original.cjs").write_text(git("show", PIN+":dist/moongate.js"))
    released = tmp/"released.json"
    released.write_text(git("show", PIN+":.moongate.json"))
    cases = json.loads((ROOT/".moongate.cases.json").read_text())["cases"]
    for case in cases:
        a, b = compare(tmp, case["base"], case["head"], released)
        print(case["id"], "matched", sum(e["bytes"] for e in b), "bytes", flush=True)
    for name, policy in [("shipped", released), ("candidate", ROOT/".moongate.json")]:
        config = json.loads(policy.read_text())
        rule, = config["rules"]
        file = tmp/"many.json"
        for n in (1, 10, 20):
            config["rules"] = [{**rule, "id": "check_"+str(i)} for i in range(n)]
            file.write_text(json.dumps(config))
            a, b = compare(tmp, "a0640da", "c31e9da", file)
            assert len(a) == len(b) == 1
            print(name, n, "rules, Git processes", a[0]["calls"], "->", b[0]["calls"], flush=True)


if __name__ == "__main__":
    with TemporaryDirectory() as work:
        run(Path(work))
