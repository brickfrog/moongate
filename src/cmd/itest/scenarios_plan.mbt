///|
/// The offline plan is useful only if it matches the live transport, including
/// context, scope, batching and UTF-8 byte counts.
async fn test_plan(fixture : Fixture) -> Unit {
  let repo = new_repo()
  repo.write(
    ".moongate.json",
    config([
      rule([("id", "first"), ("context", strings(["guide.md"]))]),
      rule([("id", "second")]),
      rule([("id", "other"), ("globs", strings(["elsewhere/**"]))]),
      rule([("id", "last"), ("context", strings(["guide.md"]))]),
    ]),
  )
  repo.write("guide.md", "guide text\n")
  let base = repo.commit("base")
  repo.write("src/main.py", "patch text — ✓\n")
  repo.write("docs/notes.txt", "unselected text\n")
  repo.write("guide.md", "revised text\n")
  let head = repo.commit("head")
  repo.write(".moongate.json", config([]))
  let args = ["plan", "--base", base, "--config-ref", base, "--format", "json"]
  let before = fixture.requests.length()
  let summary = run_cli(repo, args, key=None, base_url=Some(fixture.origin))
  expect_exit("plan needs no key", summary, 0)
  let doc = report(summary)
  check(
    "plan resolves base policy and head",
    text_of(field(doc, "config_ref")) == base &&
    text_of(field(doc, "head")) == head &&
    text_of(field(doc, "kind")) == "plan",
    clip(summary.stdout),
  )
  check(
    "summary includes scope without repository text or answers",
    summary.stdout.contains("guide.md") &&
    summary.stdout.contains("src/main.py") &&
    !summary.stdout.contains("patch text") &&
    !summary.stdout.contains("guide text") &&
    !summary.stdout.contains("revised text") &&
    !summary.stdout.contains("compliant") &&
    field(doc, "unmatched_paths") == strings(["docs/notes.txt"]),
    clip(summary.stdout),
  )
  let rules = array_of(field(doc, "rules"))
  check(
    "original order, distinct context and skipped scope",
    rules.length() == 4 &&
    text_of(field(rules[0], "batch")) == "1" &&
    text_of(field(rules[1], "batch")) == "2" &&
    text_of(field(rules[2], "status")) == "not_applicable" &&
    field(rules[2], "batch") is Null &&
    text_of(field(rules[3], "batch")) == "1",
    clip(summary.stdout),
  )
  let batches = array_of(field(doc, "requests"))
  check(
    "default plan omits bodies",
    batches.length() == 2 && field(batches[0], "body") is Null,
    clip(summary.stdout),
  )
  let exported = run_cli(
    repo,
    args + ["--include-requests"],
    base_url=Some(fixture.origin),
  )
  expect_exit("export succeeds", exported, 0)
  let requests = array_of(field(report(exported), "requests"))
  check(
    "only evidence in scope is exported",
    exported.stdout.contains("patch text") &&
    exported.stdout.contains("guide text") &&
    exported.stdout.contains("revised text") &&
    !exported.stdout.contains("unselected text") &&
    !exported.stdout.contains(dummy_key),
    clip(exported.stdout),
  )
  let plain = run_cli(
    repo,
    ["plan", "--base", base, "--config-ref", base],
    key=None,
  )
  check(
    "text plan is offline and does not include evidence",
    plain.code == 0 &&
    plain.stdout.contains("No API calls") &&
    !plain.stdout.contains("patch text"),
    clip(plain.stdout),
  )
  expect_exit(
    "no accidental payload in text output",
    run_cli(repo, ["plan", "--base", base, "--include-requests"]),
    2,
  )
  check(
    "plan made no calls",
    before == fixture.requests.length(),
    "request sent",
  )
  fixture.queue_json(
    response([("first", decisive("compliant")), ("last", decisive("compliant"))]),
  )
  fixture.queue_json(response([("second", decisive("compliant"))]))
  args[0] = "check"
  let checked = run_cli(repo, args, base_url=Some(fixture.origin))
  expect_exit("same policy evaluates", checked, 0)
  check(
    "exact batch count",
    requests.length() == 2 && fixture.requests.length() == before + 2,
    clip(checked.stdout),
  )
  for i, request in requests {
    let body = text_of(field(request, "body"))
    check(
      "batch \{i} byte count and exact wire body",
      body == fixture.requests[before + i].raw_body &&
      text_of(field(request, "bytes")) ==
      @utf8.encode(body).length().to_string(),
      clip(body),
    )
  }
}

///|
async fn test_plan_budget(fixture : Fixture) -> Unit {
  let before = fixture.requests.length()
  let (bad, from) = unevaluable_repo("oversized", "advisory")
  let rejected = run_cli(
    bad,
    ["plan", "--base", from, "--format", "json"],
    key=None,
  )
  expect_exit("plan reports even advisory evidence errors", rejected, 2)
  check(
    "unplannable rule has no request",
    array_of(field(report(rejected), "requests")).is_empty() &&
    rejected.stdout.contains("byte request budget"),
    clip(rejected.stdout),
  )
  let repo = new_repo()
  let padding = StringBuilder()
  for _ in 0..<13000 {
    padding.write_string("語")
  }
  let large = rule([])
    .stringify()
    .replace_all(
      old="Does the change log credentials?",
      new=padding.to_string(),
    )
  repo.write(
    ".moongate.json",
    config([
      @json.parse(large),
      @json.parse(large.replace_all(old="no_secret_logging", new="another")),
    ]),
  )
  let base = repo.commit("policy")
  repo.write("src/a.py", "one\n")
  repo.commit("head") |> ignore
  let split = run_cli(
    repo,
    ["plan", "--base", base, "--format", "json", "--include-requests"],
    key=None,
  )
  expect_exit("large questions can be packed separately", split, 0)
  let requests = array_of(field(report(split), "requests"))
  check(
    "questions split on encoded bytes",
    requests.length() == 2 &&
    requests.all(fn(request) {
      @utf8.encode(text_of(field(request, "body"))).length() <= 65536
    }),
    clip(split.stdout),
  )
  check(
    "budget planning made no calls",
    before == fixture.requests.length(),
    "request sent",
  )
}
