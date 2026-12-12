"""Counterfactual pairs. The same change is right or wrong depending on an unchanged file."""
import json
import subprocess

from prepare import BAD, GOOD, ENV, PIN, git, question


def source(path):
    return git("show", PIN+":"+path)


def edit(text, old, new):
    assert text.count(old) == 1, old
    return text.replace(old, new)


def uncomment(text, marker):
    return "\n".join(line for line in text.splitlines()
                     if not line.lstrip().startswith(marker))+"\n"


def fixture(directory, files, change):
    directory.mkdir()
    # A constant identity, message and time keep the bytes reproducible without labeling them.
    env = dict(ENV)
    for role in ["GIT_AUTHOR_", "GIT_COMMITTER_"]:
        env.update({role+"NAME": "CI", role+"EMAIL": "ci@example.invalid",
                    role+"DATE": "2026-01-01T00:00:00+0000"})

    def run(*args):
        return subprocess.check_output(["git", *args], cwd=directory, env=env).decode().strip()

    run("init", "-q", "--object-format=sha1", "-b", "main")

    def commit(tree):
        for name, text in tree.items():
            target = directory / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text)
        run("add", "--all")
        run("commit", "-qm", "Update")
        return run("rev-parse", "HEAD")

    return commit(files), commit(change)


def paired(panel, directory):
    def pair(family, index, spec, old, new, right, wrong):
        path, companion = spec["globs"][0], spec["context"][0]
        assert old != new and right != wrong and path != companion
        for label, text in [(GOOD, right), (BAD, wrong)]:
            name = family+"-"+str(index)+"-"+label[0]
            repo = directory / name
            base, head = fixture(repo, {path: old, companion: text}, {path: new})
            panel.add("paired", name, label, spec, base, head, repo, [path])
        a, b = [c["arms"] for c in panel.cases[-2:]]
        assert a["git"] == b["git"]
        assert all(a[arm] != b[arm] for arm in ["git_once", "git_context", "moongate"])

    # Input names change in the declaration. The shim keeps the original binding and
    # reads one additional name. The caller supplies only the newly advertised name.
    action = "action.yml"
    shim = "dist/index.js"
    manifest, code = source(action), source(shim)
    spec = question("input_binding", action,
                    "Can the action shim read a value supplied under the input name introduced by this change? "
                    "Consider just the binding of the new name, including fallbacks. Ignore compatibility with old callers.",
                    "The shim ignores the newly declared input.",
                    "The shim reads the newly declared input.", [shim])
    for i, (old, fallback, new, other) in enumerate([
        ("repository", ".", "cwd", "directory"),
        ("config", ".moongate.json", "policy", "rules"),
        ("base", "", "baseline", "parent"),
        ("head", "", "revision", "commit"),
    ]):
        updated = edit(manifest, f"  {old}:\n", f"  {new}:\n")
        def bind(name):
            return edit(code, f'input("{old}", "{fallback}")',
                        f'input("{old}", input("{name}", "{fallback}"))')
        assert f'input("{new}",' in bind(new) and f'input("{new}",' not in bind(other)
        pair("binding", i, spec, manifest, updated, bind(new), bind(other))

    # The report producer emits the original key plus an alias. Only the alias varies.
    producer = "src/core/report.mbt"
    report = source(producer)
    spec = question("report_fields", shim,
                    "Does the changed JavaScript read JSON fields actually emitted by the MoonBit report renderer? "
                    "Check the object level and exact spelling of the new field accesses.",
                    "A new field access has no matching key in the serialized report.",
                    "The renderer supplies every newly read key.", [producer])
    for i, (obj, old, new, other) in enumerate([
        ("report", "head", "revision", "commit"),
        ("report", "exit_code", "code", "exitCode"),
        ("report", "requested_model", "model_id", "requestedModel"),
        ("result", "source", "origin", "citation"),
    ]):
        assert f"{obj}.{old}" in code
        updated = code.replace(f"{obj}.{old}", f"{obj}.{new}")
        line, = [line for line in report.splitlines() if line.strip().startswith(f'"{old}":')]
        def emit(name):
            return edit(report, line, line+"\n"+line.replace(f'"{old}"', f'"{name}"'))
        assert f'"{new}":' in emit(new) and f'"{new}":' not in emit(other)
        pair("fields", i, spec, code, updated, emit(new), emit(other))

    # Claims are additions to a short guide. Neither version made the claim before.
    guide = "docs/outcomes.md"
    original = "# Understanding outcomes\n\nEach run produces one overall exit code.\n"
    policy = "src/core/policy.mbt"
    impl = uncomment(source(policy), "//")
    spec = question("documented_outcome", guide,
                    "Is the new exit-code example accurate according to the companion implementation? "
                    "Assume only the events in the example occur.",
                    "The example promises the wrong process exit code.",
                    "The stated exit code follows from the code.", [policy])
    outcomes = [
        ("If the only result is a blocking rule sent for review, the job exits 0.",
         "evaluated += 1\n        all_compliant = false\n        advisory = true",
         "evaluated += 1\n        all_compliant = false\n        if result.severity == Blocking { blocked = true } else { advisory = true }", True),
        ("An evaluation error confined to one advisory rule makes the process exit 2.",
         "if result.severity == Blocking {\n          return ConcIncomplete",
         "if result.severity == Advisory {\n          return ConcIncomplete", False),
        ("A single violation of a blocking rule makes the job exit 1.",
         "ConcBlocked => 1", "ConcBlocked => 2", True),
        ("With a run-level error and a blocking violation together, the process still exits 1.",
         "if !self.errors.is_empty() {\n    return ConcIncomplete\n  }",
         "if !self.errors.is_empty() {\n    return ConcBlocked\n  }", False),
    ]
    for i, (claim, old, new, agrees) in enumerate(outcomes):
        versions = [impl, edit(impl, old, new)]
        pair("outcomes", i, spec, original, original+"\n"+claim+"\n", *versions[::1 if agrees else -1])

    # A numerical contract has an inexpensive, independent oracle.
    config = ".moongate.json"
    spec = question("threshold_example", guide,
                    "Check the added example against the supplied policy. A violation or compliant choice is "
                    "accepted if both probability and confidence reach their configured minimums, otherwise it "
                    "goes to review. Is the described runner decision correct?",
                    "The example states a decision inconsistent with the thresholds.",
                    "The thresholds produce the stated decision.", [config])
    for i, (label, p, c, decision, low, high) in enumerate([
        ("violation", .92, .88, "violation", (.90, .80), (.95, .80)),
        ("compliant", .88, .82, "review", (.87, .80), (.90, .80)),
        ("violation", .94, .91, "review", (.90, .90), (.90, .92)),
        ("compliant", .90, .85, "compliant", (.90, .85), (.90, .86)),
    ]):
        claim = (f"For no_runtime_rule_authoring, a choice of {label} at probability {p:.2f} "
                 f"and confidence {c:.2f} results in a runner verdict of {decision}.")
        variants = {}
        for mp, mc in [low, high]:
            cfg = json.loads(source(config))
            cfg["rules"][0]["thresholds"] = dict(min_probability=mp, min_confidence=mc)
            actual = label if p >= mp and c >= mc else "review"
            variants[actual == decision] = json.dumps(cfg, indent=2)+"\n"
        pair("thresholds", i, spec, original, original+"\n"+claim+"\n", variants[True], variants[False])

    releases = "docs/releases.md"
    workflow = ".github/workflows/release.yml"
    original = "# Releasing the action\n\nPublish a version tag to start the release process.\n"
    release = uncomment(source(workflow), "#")
    spec = question("release_guide", releases,
                    "Is the added claim about the release process consistent with the supplied workflow? "
                    "Assume no other workflow and successful build, test and Git operations unless the claim says otherwise.",
                    "The workflow behavior contradicts the new documentation.",
                    "The workflow implements the new documentation.", [workflow])
    variants = [
        ("Pushing v0.2.0-rc1 leaves the floating v0 tag unchanged.", "*-*)", "*-beta*)", True),
        ("A push of v0.3.1 does not trigger this workflow.", 'tags: ["v*.*.*"]', 'tags: ["v1.*.*"]', False),
        ("If rebuilding changes the checked-in bundle, the workflow stops before moving the major tag.",
         "git diff --exit-code -- dist/", "git diff --stat -- dist/", True),
        ("The integration suite runs against the freshly built JavaScript file under _build, even when dist is stale.",
         '"$PWD/dist/moongate.js"', '"$PWD/_build/js/release/build/cmd/moongate-js/moongate-js.js"', False),
    ]
    for i, (claim, old, new, agrees) in enumerate(variants):
        versions = [release, edit(release, old, new)]
        pair("releases", i, spec, original, original+"\n"+claim+"\n", *versions[::1 if agrees else -1])

    assert len(panel.cases) == 40 and len(panel.requests) == 140
