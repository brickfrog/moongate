///|
/// Replay must reject lost coverage and newly exposed paths, even when the
/// same number of requests would be sent.
async fn test_replay(fixture : Fixture) -> Unit {
  let repo = new_repo()
  let before = fixture.requests.length()
  repo.write(".moongate.json", config([rule([])]))
  repo.write("guide.md", "private context text\n")
  let base = repo.commit("base")
  repo.write("src/real.py", "private production text\n")
  repo.write("src/test.py", "test only\n")
  let head = repo.commit("code")
  repo.write("notes.md", "a note\n")
  let docs = repo.commit("notes")
  let expected : Json = {
    "no_secret_logging": { "paths": ["src/real.py"], "context": ["guide.md"] },
  }
  let cases : Json = {
    "version": 1,
    "cases": [
      {
        "id": "code",
        "base": base.to_json(),
        "head": head.to_json(),
        "expect": expected,
      },
      {
        "id": "docs",
        "base": head.to_json(),
        "head": docs.to_json(),
        "expect": Json::object({}),
      },
    ],
  }
  repo.write(".moongate.cases.json", cases.stringify())
  let candidate = config([
    rule([
      ("exclude", strings(["src/test.py"])),
      ("context", strings(["guide.md"])),
    ]),
  ])
  repo.write(".moongate.json", candidate)
  let args = ["replay", "--against", base, "--format", "json"]
  let comp = run_cli(repo, args, key=None, base_url=Some(fixture.origin))
  expect_exit("replay accepts candidate without a key", comp, 0)
  let doc = report(comp)
  let rows = array_of(field(doc, "cases"))
  check(
    "offline comparison summarizes both policies and skipped changes",
    text_of(field(doc, "asserted")) == "2" &&
    text_of(field(doc, "changed_cases")) == "1" &&
    text_of(field(field(doc, "current"), "requests")) == "1" &&
    text_of(field(field(doc, "previous"), "requests")) == "1" &&
    field(field(rows[0], "current"), "scope") == expected &&
    text_of(field(rows[1], "requests_changed")) == "false",
    clip(comp.stdout),
  )
  check(
    "delta identifies context and removed patch without contents",
    comp.stdout.contains("+ no_secret_logging context guide.md") &&
    comp.stdout.contains("- no_secret_logging patch src/test.py") &&
    !comp.stdout.contains("private") &&
    !comp.stdout.contains("Does the change"),
    clip(comp.stdout),
  )
  let old = run_cli(repo, ["replay", "--config-ref", base])
  expect_exit("wrong paths fail even with the same request count", old, 1)
  check(
    "unexpected paths and missing context are explained",
    old.stdout.contains("mismatch: - no_secret_logging context guide.md") &&
    old.stdout.contains("mismatch: + no_secret_logging patch src/test.py") &&
    old.stdout.contains("1 mismatched") &&
    !old.stdout.contains("private"),
    clip(old.stdout),
  )
  repo.write(".moongate.json", config([]))
  expect_exit("a dropped rule cannot pass", run_cli(repo, ["replay"]), 1)
  repo.write(".moongate.json", config([rule([("globs", strings(["**"]))])]))
  expect_exit(
    "a skipped case now leaking a file fails",
    run_cli(repo, ["replay"]),
    1,
  )
  repo.write(
    ".moongate.json",
    config([rule([("context", strings(["missing.md"]))])]),
  )
  let missing = run_cli(repo, ["replay", "--format", "json"])
  expect_exit("unreadable candidate evidence beats mismatch", missing, 2)
  check(
    "evidence errors are counted separately",
    text_of(field(field(report(missing), "current"), "incomplete")) == "1" &&
    missing.stdout.contains("missing.md"),
    clip(missing.stdout),
  )
  let bad = repo.commit("missing context")
  repo.write(".moongate.json", candidate)
  let fixed = run_cli(repo, ["replay", "--against", bad])
  expect_exit(
    "a fixed candidate can improve on an unavailable baseline", fixed, 0,
  )
  check(
    "baseline errors remain visible",
    fixed.stdout.contains("previous error: "),
    clip(fixed.stdout),
  )
  let manifest : Json = {
    "version": 1,
    "cases": [
      { "id": "compare", "base": base.to_json(), "head": head.to_json() },
    ],
  }
  repo.write("history.json", manifest.stringify())
  let compare = args + ["--cases", "history.json"]
  repo.write(
    ".moongate.json",
    config([rule([("thresholds", thresholds(0.8, 0.7))])]),
  )
  let threshold_change = run_cli(repo, compare)
  expect_exit("compare-only cases", threshold_change, 0)
  expect_exit(
    "strict comparisons reject cases that assert nothing",
    run_cli(repo, compare + ["--require-expectations"]),
    2,
  )
  check(
    "routing change needs no fresh requests",
    text_of(field(report(threshold_change), "changed_cases")) == "0" &&
    text_of(field(report(threshold_change), "policy_changed")) == "true" &&
    text_of(field(report(threshold_change), "asserted")) == "0" &&
    threshold_change.stdout.contains("min_probability 0.9 -> 0.8") &&
    threshold_change.stdout.contains("min_confidence 0.8 -> 0.7"),
    clip(threshold_change.stdout),
  )
  repo.write(".moongate.json", config([rule([("severity", "blocking")])]))
  let blocking = run_cli(repo, compare)
  check(
    "a stronger gate is visible even without new evidence",
    text_of(field(report(blocking), "changed_cases")) == "0" &&
    blocking.stdout.contains("severity advisory -> blocking"),
    clip(blocking.stdout),
  )
  repo.write(
    ".moongate.json",
    config([rule([])]).replace_all(
      old="Does the change",
      new="Does this change",
    ),
  )
  let edited = run_cli(repo, compare)
  check(
    "prompt-only changes require fresh answers",
    text_of(field(report(edited), "changed_cases")) == "1" &&
    edited.stdout.contains("question changed") &&
    !edited.stdout.contains("Does this change") &&
    field(array_of(field(report(edited), "cases"))[0], "scope_changes") ==
    Json::array([]),
    clip(edited.stdout),
  )
  for model in ["jev-1.14.0", "jev-preview"] {
    repo.write(
      ".moongate.json",
      config([rule([])]).replace_all(old="jev-1.13.0", new=model),
    )
    let switched = run_cli(repo, compare)
    let result = report(switched)
    let prepared = run_cli(repo, [
      "plan", "--base", base, "--head", head, "--format", "json",
    ])
    let batch = array_of(field(report(prepared), "requests"))[0]
    check(
      "a model change invalidates answers even if serialized lengths agree",
      text_of(field(result, "changed_cases")) == "1" &&
      text_of(field(result, "model")) == model &&
      field(field(result, "current"), "bytes") == field(batch, "bytes") &&
      (
        field(field(result, "current"), "bytes") ==
        field(field(result, "previous"), "bytes")
      ) ==
      (model == "jev-1.14.0"),
      clip(switched.stdout),
    )
  }
  for
    invalid in [
      ["replay", "--cases", "history.json"],
      ["replay", "--against", "no-such-ref"],
      ["replay", "--cases", "unavailable.json"],
      ["replay", "--format", "github"],
      ["replay", "--include-requests"],
    ] {
    expect_exit("reject invalid replay", run_cli(repo, invalid), 2)
  }
  repo.write(
    ".moongate.cases.json",
    cases.stringify().replace_all(old=base, new="missing-commit"),
  )
  let moved = run_cli(repo, ["replay", "--format", "json"])
  expect_exit("missing historical commits fail closed", moved, 2)
  check(
    "missing revision names its case",
    moved.stdout.contains("Case 'code'") &&
    moved.stdout.contains("Fetch more history"),
    clip(moved.stdout),
  )
  check(
    "replay made no calls",
    fixture.requests.length() == before,
    "request sent",
  )
}
