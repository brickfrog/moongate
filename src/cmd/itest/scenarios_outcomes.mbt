///|
/// Score the two kinds of direct error independently. Lowering a cutoff
/// cannot correct a high-confidence wrong label.
async fn test_outcomes(fixture : Fixture) -> Unit {
  let repo = new_repo()
  let origin = Some(fixture.origin)
  let id = "no_secret_logging"
  repo.write(".moongate.json", config([rule([])]))
  let base = repo.commit("base")
  let mut from = base
  let mut count = 0
  for
    (outcome, content) in [
      ("violation", "print(credential)\n"),
      ("compliant", "print('ready')\n"),
      ("review", "emit(settings)\n"),
    ] {
    repo.write("src/a.py", content)
    let head = repo.commit(outcome)
    let args = [
      "case",
      "--base",
      from,
      "--head",
      head,
      "--id",
      outcome,
      "--label",
      id + "=" + outcome,
    ]
    if count > 0 {
      args.push("--from")
      args.push(".moongate.cases.json")
    }
    let suite = run_cli(repo, args, key=None)
    expect_exit("append a labeled change without a key", suite, 0)
    count += 1
    check(
      "appending preserves earlier cases",
      array_of(field(report(suite), "cases")).length() == count,
      clip(suite.stdout),
    )
    repo.write(".moongate.cases.json", suite.stdout)
    from = head
  }
  let before = fixture.requests.length()
  // A later failing preflight must prevent even the first valid request.
  repo.write(".moongate.json", config([]))
  let cmd = ["record", "--max-requests", "3", "--config-ref", base]
  let cases = @utf8.decode(
    @fs.read_file(repo.path + "/.moongate.cases.json").binary()[:],
  )
  repo.write("broken.json", cases.replace_all(old=from, new="unknown-commit"))
  let broken = run_cli(repo, cmd + ["--cases", "broken.json"], base_url=origin)
  expect_exit(
    "an unresolved last case aborts the entire request plan", broken, 2,
  )
  check(
    "the first two changes cost nothing on preflight failure",
    fixture.requests.length() == before,
    clip(broken.stderr),
  )
  let all_kinds = cases.replace_all(
    old="\"version\": 1",
    new="\"version\": 1, \"require_coverage\": [\"scope\",\"violation\",\"compliant\",\"review\"]",
  )
  repo.write(".moongate.cases.json", all_kinds)
  let extra = rule([("id", "new_rule"), ("globs", strings(["docs/**"]))])
  repo.write(".moongate.json", config([rule([]), extra]))
  let uncovered = run_cli(
    repo,
    ["record", "--max-requests", "3"],
    base_url=origin,
  )
  expect_exit("coverage is checked before recording", uncovered, 2)
  check(
    "missing labels name the untested rule without spending",
    uncovered.stderr.contains("new_rule") && fixture.requests.length() == before,
    clip(uncovered.stderr),
  )
  for label in ["compliant", "violation", "insufficient_evidence"] {
    fixture.queue_json(response([(id, decisive(label))]))
  }
  let saved = run_cli(repo, cmd, base_url=origin)
  expect_exit("record using policy from a fixed commit", saved, 0)
  repo.write(".moongate.answers.json", saved.stdout)
  let missing = run_cli(repo, ["replay", "--format", "json"], key=None)
  expect_exit(
    "a rule outside all saved scopes fails required coverage", missing, 1,
  )
  let doc = report(missing)
  check(
    "the coverage report separates a rule without examples from failed decisions",
    array_of(field(doc, "policy_mismatches")).length() == 4 &&
    field(field(field(doc, "scores"), "new_rule"), "selected") ==
    Json::number(0) &&
    field(field(field(doc, "scores"), id), "scope_matched") == Json::number(3),
    clip(missing.stdout),
  )
  let replay = ["replay", "--config-ref", base]
  let actual = run_cli(repo, replay + ["--format", "json"], key=None)
  expect_exit("confident mistakes fail despite advisory severity", actual, 1)
  let result = report(actual)
  let score = field(field(result, "scores"), id)
  check(
    "wrong passes, false alarms, and desired reviews have distinct counters",
    field(score, "caught") == Json::number(0) &&
    field(score, "wrong_passes") == Json::number(1) &&
    field(score, "interrupted") == Json::number(1) &&
    field(score, "false_alarms") == Json::number(1) &&
    field(score, "sent_to_review") == Json::number(1) &&
    field(score, "runs") == Json::number(3) &&
    field(result, "mismatches") == Json::number(2) &&
    field(field(score, "thresholds"), "feasible") is False,
    clip(actual.stdout),
  )
  let text = run_cli(repo, replay, key=None)
  check(
    "explain both an unsolvable cutoff change and a single observation",
    text.stdout.contains("Thresholds alone cannot resolve") &&
    text.stdout.contains("Repeatability is unknown") &&
    !text.stdout.contains("print("),
    clip(text.stdout),
  )
  check(
    "replay never recontacts the service",
    fixture.requests.length() == before + 3,
    clip(text.stdout),
  )
}
