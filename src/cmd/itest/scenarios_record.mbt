///|
/// Exercise the entire path from Git to a reviewed suite, bounded recording
/// against the local service, then offline reuse of exactly those requests.
async fn test_record(fixture : Fixture) -> Unit {
  let repo = new_repo()
  let before = fixture.requests.length()
  let origin = Some(fixture.origin)
  let id = "no_secret_logging"
  let policy = config([
    rule([]),
    rule([("id", "second")]),
    rule([("id", "unlabeled")]),
    rule([("id", "separate"), ("globs", strings(["*.md"]))]),
  ])
  repo.write(".moongate.json", policy)
  let base = repo.commit("starting policy")
  repo.write("src/real.py", "private café text\n")
  repo.write("notes.md", "another private file\n")
  let head = repo.commit("change")
  let cmd = ["case", "--id", "mistake", "--base", "HEAD~1"]
  let labels = ["--label", id + "=violation", "--label", "second=review"]
  let draft = run_cli(repo, cmd + labels, key=None)
  expect_exit("capture is offline", draft, 0)
  let entry = array_of(field(report(draft), "cases"))[0]
  let scope = field(entry, "expect")
  check(
    "capture pins refs, labels only requested rules and includes no source",
    field(entry, "base") == base.to_json() &&
    field(entry, "head") == head.to_json() &&
    field(field(scope, id), "outcome") == Json::string("violation") &&
    field(field(scope, "second"), "outcome") == Json::string("review") &&
    field(field(scope, "unlabeled"), "outcome") is Null &&
    field(field(scope, "separate"), "paths") == strings(["notes.md"]) &&
    !draft.stdout.contains("private"),
    clip(draft.stdout),
  )
  let cases = draft.stdout.replace_all(
    old="\"version\": 1",
    new="\"version\": 1, \"runs\": 2",
  )
  repo.write(".moongate.cases.json", cases)
  for
    args in [
      ["--label", "not_selected=compliant"],
      ["--label", "second=pass"],
      ["--label", "second"],
      ["--label", "second=review", "--label", "second=compliant"],
      ["--from", ".moongate.cases.json"],
    ] {
    let invalid = run_cli(repo, cmd + args)
    expect_exit("invalid draft is rejected", invalid, 2)
    check(
      "invalid draft prints no file",
      invalid.stdout.is_empty(),
      clip(invalid.stdout),
    )
  }
  let duplicate = run_cli(repo, [
    "case", "--id", "same_again", "--from", ".moongate.cases.json", "--base", base,
    "--head", head, "--label", "second=review",
  ])
  // Equivalent refs may arrive via a hand-authored file too.
  let duplicate_cases = cases.replace_all(
    old="\"cases\": [",
    new="\"cases\": [{\"id\":\"also\",\"base\":\"HEAD~1\",\"head\":\"HEAD\",\"expect\":" +
      scope.stringify() +
      "},",
  )
  repo.write("duplicate.json", duplicate_cases)
  let dup = run_cli(repo, ["replay", "--cases", "duplicate.json"])
  expect_exit("the same labeled change cannot inflate the sample", dup, 2)
  check(
    "duplicate labels have a useful diagnostic",
    dup.stdout.contains("already has an outcome"),
    clip(dup.stdout),
  )
  expect_exit("a duplicate capture is rejected", duplicate, 2)
  let preview = run_cli(repo, ["record", "--format", "json"], base_url=origin)
  expect_exit("record previews even with credentials", preview, 0)
  let preview_doc = report(preview)
  let batches = array_of(field(preview_doc, "requests"))
  let batch = batches[0]
  let digest = text_of(field(batch, "sha256"))
  check(
    "two labels share a paid batch and an unlabeled-only batch is skipped",
    batches.length() == 1 &&
    field(preview_doc, "needed") == Json::number(2) &&
    field(batch, "rules") == strings([id, "second", "unlabeled"]) &&
    digest.length() == 64 &&
    !preview.stdout.contains("private"),
    clip(preview.stdout),
  )
  let plan = report(
    run_cli(repo, [
      "plan", "--base", base, "--format", "json", "--include-requests",
    ]),
  )
  let expected = array_of(field(plan, "requests"))[0]
  check(
    "plan and record agree on exact request",
    field(expected, "sha256") == field(batch, "sha256"),
    digest,
  )
  let no_answers = run_cli(
    repo,
    ["replay", "--format", "json"],
    base_url=origin,
  )
  expect_exit("missing recordings leave a suite incomplete", no_answers, 2)
  check(
    "missing answers point to the needed batch",
    no_answers.stdout.contains(digest) &&
    field(report(no_answers), "missing_answers") == Json::number(2),
    clip(no_answers.stdout),
  )
  let capped = ["record", "--max-requests", "2"]
  for invalid in ["0", "1", "2.5", "NaN", "2147483648"] {
    let denied = run_cli(
      repo,
      ["record", "--max-requests", invalid],
      base_url=origin,
    )
    expect_exit("undersized or invalid cap \{invalid}", denied, 2)
    check(
      "no output artifact for rejected cap",
      denied.stdout.is_empty(),
      clip(denied.stdout),
    )
  }
  repo.write("bad.json", cases.replace_all(old="notes.md", new="wrong.md"))
  repo.write(
    "huge.json",
    cases.replace_all(old="\"runs\": 2", new="\"runs\": 2147483647"),
  )
  for
    args in [
      ["--cases", "bad.json"],
      ["--cases", "duplicate.json"],
      ["--cases", "huge.json"],
      ["--reuse", "absent.json"],
    ] {
    expect_exit(
      "all preflight checks run before spending",
      run_cli(repo, capped + args, base_url=origin),
      2,
    )
  }
  for moving_name in ["jev-latest", "jev-preview"] {
    repo.write(
      ".moongate.json",
      policy.replace_all(old="jev-1.13.0", new=moving_name),
    )
    expect_exit(
      "record requires a model pin",
      run_cli(repo, capped, base_url=origin),
      2,
    )
    expect_exit("replay requires a model pin", run_cli(repo, ["replay"]), 2)
  }
  repo.write(".moongate.json", policy)
  check(
    "no HTTP during case creation, replay, preview or preflight failures",
    fixture.requests.length() == before,
    fixture.requests.length().to_string(),
  )
  let borderline = answer(
    "violation",
    [("violation", 0.89), ("compliant", 0.1), ("insufficient_evidence", 0.01)],
    0.91,
  )
  let batch_answer = fn(first : Json) {
    response([
      (id, first),
      ("second", decisive("insufficient_evidence")),
      ("unlabeled", decisive("compliant")),
    ])
  }
  let first = batch_answer(borderline)
    .stringify()
    .replace_all(old="\"usage\":", new="\"trace\":\"redact-this\",\"usage\":")
  fixture.queue(first)
  fixture.queue("do not save the service error", status=503)
  let partial = run_cli(repo, capped, base_url=origin)
  expect_exit("an interrupted recording fails without retry", partial, 2)
  check(
    "partial success can resume without leaking source, secrets or service details",
    fixture.requests.length() == before + 2 &&
    fixture.last().auth == "Bearer " + dummy_key &&
    fixture.last().raw_body == text_of(field(expected, "body")) &&
    array_of(field(field(report(partial), "recordings"), digest)).length() == 1 &&
    partial.stderr.contains("--reuse") &&
    !partial.stdout.contains("private") &&
    !partial.stdout.contains("redact-this") &&
    !partial.stdout.contains(dummy_key) &&
    !partial.stderr.contains("do not save"),
    clip(partial.stdout + partial.stderr),
  )
  repo.write("saved.json", partial.stdout)
  let replay = ["replay", "--answers", "saved.json", "--format", "json"]
  expect_exit("a short recording cannot pass", run_cli(repo, replay), 2)
  let reuse = ["record", "--reuse", "saved.json"]
  let remaining = run_cli(repo, reuse, key=None)
  check(
    "only the remaining answer needs a call",
    remaining.stdout.contains("1 saved, 1 needed"),
    clip(remaining.stdout),
  )
  fixture.queue_json(batch_answer(decisive("violation")))
  let full = run_cli(repo, reuse + ["--max-requests", "1"], base_url=origin)
  expect_exit("top up a partial recording", full, 0)
  let responses = array_of(field(field(report(full), "recordings"), digest))
  check(
    "recorded responses retain both observations and billed input tokens",
    responses.length() == 2 &&
    field(responses[0], "input_tokens") == Json::number(10) &&
    field(responses[0], "answers") != field(responses[1], "answers"),
    clip(full.stdout),
  )
  repo.write("saved.json", full.stdout)
  let reused = run_cli(repo, reuse + ["--max-requests", "0"], key=None)
  expect_exit("complete reuse works offline", reused, 0)
  check(
    "no-op reuse is byte stable",
    reused.stdout == full.stdout,
    clip(reused.stdout),
  )
  let unstable = run_cli(repo, replay, key=None)
  expect_exit("a single dissenting repeat fails replay", unstable, 1)
  let scores = field(report(unstable), "scores")
  let row = field(scores, id)
  check(
    "repeat changes and insufficient evidence count per example",
    field(row, "unstable") == Json::number(1) &&
    field(row, "repeated") == Json::number(1) &&
    field(row, "scored") == Json::number(1) &&
    field(row, "runs") == Json::number(2) &&
    field(row, "caught") == Json::number(0) &&
    field(field(scores, "second"), "sent_to_review") == Json::number(1) &&
    field(field(scores, "second"), "insufficient_evidence") == Json::number(1) &&
    !unstable.stdout.contains("private") &&
    !unstable.stdout.contains("Does the change"),
    clip(unstable.stdout),
  )
  let relaxed = policy.replace_all(
    old="\"min_probability\":0.9",
    new="\"min_probability\":0.89",
  )
  repo.write(".moongate.json", relaxed)
  let improved = run_cli(repo, replay + ["--against", base], key=None)
  expect_exit(
    "re-score thresholds with exactly the same observations", improved, 0,
  )
  let result = report(improved)
  check(
    "offline comparison scores both sides and records the decision change",
    field(field(field(result, "scores"), id), "caught") == Json::number(1) &&
    field(field(field(result, "previous_scores"), id), "unstable") ==
    Json::number(1) &&
    field(result, "changed_cases") == Json::number(0) &&
    field(field(result, "outcome_comparison"), "improved") == Json::number(1),
    clip(improved.stdout),
  )
  repo.write("baseline.json", relaxed)
  let worse = run_cli(
    repo,
    replay + ["--config-ref", base, "--baseline", "baseline.json"],
    key=None,
  )
  expect_exit("compare a file with a committed candidate", worse, 1)
  let delta = field(report(worse), "outcome_comparison")
  check(
    "a regression counts once across repeats",
    field(delta, "compared") == Json::number(2) &&
    field(delta, "regressed") == Json::number(1) &&
    field(delta, "improved") == Json::number(0),
    clip(worse.stdout),
  )
  // Both policies miss the same example. The new cutoff also loses the
  // second run, which was previously correct.
  repo.write(
    "strict.json",
    policy.replace_all(
      old="\"min_probability\":0.9",
      new="\"min_probability\":0.99",
    ),
  )
  let strict = replay + ["--config", "strict.json"]
  expect_exit(
    "against requires the candidate path at the comparison commit",
    run_cli(repo, strict + ["--against", base], key=None),
    2,
  )
  repo.write("baseline.json", policy)
  let still_failing = run_cli(
    repo,
    strict + ["--baseline", "baseline.json"],
    key=None,
  )
  expect_exit("both policies miss the same case", still_failing, 1)
  let paired = report(still_failing)
  let runs = field(paired, "run_comparison")
  let changed = match array_of(field(paired, "cases")) {
    [row] => array_of(field(row, "run_changes"))
    _ => []
  }
  check(
    "per-run results expose a lost catch on an already failing case",
    field(field(paired, "outcome_comparison"), "regressed") == Json::number(0) &&
    field(runs, "compared") == Json::number(4) &&
    field(runs, "changed") == Json::number(1) &&
    field(runs, "regressed") == Json::number(1) &&
    changed.length() == 1 &&
    field(changed[0], "rule") == id.to_json() &&
    field(changed[0], "run") == Json::number(2) &&
    field(changed[0], "previous") == Json::string("violation") &&
    field(changed[0], "current") == Json::string("review"),
    clip(still_failing.stdout),
  )
  expect_exit(
    "reject competing baseline options",
    run_cli(repo, replay + ["--against", base, "--baseline", "baseline.json"]),
    2,
  )
  repo.write("baseline.json", config([]))
  let uncovered = run_cli(repo, replay + ["--baseline", "baseline.json"])
  expect_exit(
    "an unscored baseline does not block a working candidate", uncovered, 0,
  )
  let skipped = field(report(uncovered), "outcome_comparison")
  check(
    "untested outcomes cannot count as gains",
    field(skipped, "improved") == Json::number(0) &&
    field(skipped, "unscored") == Json::number(2) &&
    field(field(report(uncovered), "run_comparison"), "compared") ==
    Json::number(0),
    clip(uncovered.stdout),
  )
  repo.write(
    ".moongate.json",
    relaxed.replace_all(old="advisory", new="blocking"),
  )
  let blocked = run_cli(repo, replay)
  expect_exit(
    "advisory-only policy cannot silently become blocking", blocked, 1,
  )
  check(
    "the failure names the policy constraint",
    blocked.stdout.contains("requires advisory"),
    clip(blocked.stdout),
  )
  expect_exit(
    "record rejects unapproved policy even before reuse",
    run_cli(repo, capped, base_url=origin),
    2,
  )
  for
    (old, new) in [
      ("jev-1.13.0", "jev-1.14.0"),
      ("Does the change", "Does this change"),
      ("unlabeled", "replacement"),
    ] {
    repo.write(".moongate.json", relaxed.replace_all(old~, new~))
    let stale = run_cli(repo, replay, base_url=origin)
    expect_exit("a changed request invalidates recordings", stale, 2)
    check(
      "no answer crosses a request digest",
      stale.stdout.contains("missing_answers") && !stale.stdout.contains(digest),
      clip(stale.stdout),
    )
  }
  repo.write(".moongate.json", relaxed)
  for
    (old, new) in [
      ("jev-1.13.0", "jev-1.14.0"),
      ("unlabeled", "replacement"),
      ("0.95", "1.5"),
    ] {
    repo.write("saved.json", full.stdout.replace_all(old~, new~))
    expect_exit("invalid recordings fail offline", run_cli(repo, replay), 2)
    expect_exit(
      "invalid reuse never triggers paid requests",
      run_cli(repo, reuse + ["--max-requests", "2"], base_url=origin),
      2,
    )
  }
  check(
    "record used exactly three HTTP requests including the failed request",
    fixture.requests.length() == before + 3,
    fixture.requests.length().to_string(),
  )
}
