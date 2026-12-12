"""Independent checks for the paired fixture labels. Local only, never uses a key."""
import argparse
from fnmatch import fnmatchcase
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from prepare import ENV, GOOD, Panel, PIN, git
from paired import paired, source


def verify(directory, moon):
    panel = Panel("jev-1.13.0", directory)
    paired(panel, directory)
    mod = directory / "verify"
    mod.mkdir()
    (mod / "moon.mod").write_text('name = "local/probes"\nversion = "0.1.0"\n')
    files = git("ls-tree", "-r", "--name-only", PIN, "src/core").splitlines()
    templates = {Path(f).name: source(f) for f in files}
    tests = templates.pop("core_test.mbt")
    rule_helpers = tests[:tests.index('test "')]
    report_helpers = tests[tests.index("fn result_of"):tests.index('test "conclusion precedence')]
    n = 0
    for case in panel.cases:
        name = case["case"]
        root = directory / name
        family, idx, _ = name.split("-")
        i = int(idx)
        good = case["expected"] == GOOD
        content = (root / case["context"][0]).read_text()
        post = (root / case["paths"][0]).read_text()
        if family == "binding":
            # Evaluate the actual input helper and the declaration's binding in isolation.
            key = ["cwd", "policy", "baseline", "revision"][i]
            old = ["repository", "config", "base", "head"][i]
            assert f"  {key}:\n" in post and f"  {old}:\n" not in post
            helper = content[content.index("function input"):content.index("function fail")]
            expr, = re.findall(r'input\("'+old+r'", input\("[a-z]+", "[^"]*"\)\)', content)
            output = subprocess.check_output(["node", "-e", helper+"console.log("+expr+")"],
                                             env={**ENV, "INPUT_"+key.upper(): "example"})
            assert (output.strip() == b"example") == good, name
            n += 1
            continue
        if family == "releases":
            # Constrained to the exact trigger, case branch, build check and tested path.
            if i == 0:
                pattern, = re.findall(r'^            ([^ ]+)\)$', content, re.M)
                actual = fnmatchcase("v0.2.0-rc1", pattern)
            if i == 1:
                glob, = re.findall(r'tags: \["([^"]+)"\]', content)
                actual = not fnmatchcase("v0.3.1", glob)
            if i == 2:
                actual = "git diff --exit-code -- dist/" in content
            if i == 3:
                actual = '--bin-arg "$PWD/_build/' in content
            assert good == actual, name
            n += 1
            continue
        package = mod / name.replace("-", "_")
        package.mkdir()
        for filename, body in templates.items():
            (package / filename).write_text(content if filename == Path(case["context"][0]).name else body)
        if family == "outcomes":
            status = ["StatusReview, Blocking", "StatusError, Advisory",
                      "StatusViolation, Blocking", "StatusViolation, Blocking"][i]
            errors = '["error"]' if i == 3 else "[]"
            code = [0, 2, 1, 1][i]
            check = f'report_of([result_of({status})], {errors}).exit_code() == {code}'
        if family == "fields":
            key = ["revision", "code", "model_id", "origin"][i]
            assert "."+key in post
            check = ('render_report(report_of([result_of(StatusReview, Advisory)], []), FormatJson)'
                     + '.contains('+json.dumps('"'+key+'":')+')')
        if family == "thresholds":
            match, = re.findall(r'choice of (\w+) at probability (\S+) and confidence (\S+) results in a runner verdict of (\w+)', post)
            label, p, c, decision = match
            t = json.loads(content)["rules"][0]["thresholds"]
            limit = "{ min_probability: %s, min_confidence: %s }" % (t["min_probability"], t["min_confidence"])
            check = f'decide(sample_rule(Advisory, {limit}), answer_of("{label}", {p}, {c})) == Decide{decision.title()}'
        helpers = rule_helpers if family == "thresholds" else report_helpers
        (package / "oracle_test.mbt").write_text(helpers+'test "fixture" {\n  assert_eq('+check+', '+str(good).lower()+')\n}\n')
    assert n == 16
    subprocess.run([moon, "test", "--target", "native"], cwd=mod, env=ENV, check=True)
    print("Verified 24 compiled cases, 8 input bindings and 8 workflow conditions.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("moon", nargs="?", default="moon")
    with TemporaryDirectory() as d:
        verify(Path(d), parser.parse_args().moon)
