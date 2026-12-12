///|
async fn test_policy_action(fixture : Fixture) -> Unit {
  if action_entry.val.is_empty() {
    return
  }
  let repo = new_repo()
  repo.write(".moongate.json", config([rule([])]))
  let base = repo.commit("base")
  repo.write("src/a.py", "private code\n")
  let head = repo.commit("change")
  let draft = run_cli(
    repo,
    [
      "case", "--id", "##[error] ::warning:: **not a heading**", "--base", base,
      "--head", head, "--label", "no_secret_logging=compliant",
    ],
    key=None,
  )
  repo.write(".moongate.cases.json", draft.stdout)
  let clean = answer(
    "compliant",
    [("violation", 0.06), ("compliant", 0.93), ("insufficient_evidence", 0.01)],
    0.92,
  )
  fixture.queue_json(response([("no_secret_logging", clean)]))
  let saved = run_cli(
    repo,
    ["record", "--max-requests", "1"],
    base_url=Some(fixture.origin),
  )
  expect_exit("create an Action recording through the CLI", saved, 0)
  repo.write(".moongate.answers.json", saved.stdout)
  let before = fixture.requests.length()
  let summary = repo.path + "/step-summary"
  let env = [
    ("GITHUB_STEP_SUMMARY", summary),
    ("TYPESAFE_BASE_URL", fixture.origin),
    ("TYPESAFE_API_KEY", dummy_key),
  ]
  let inputs = [("REPOSITORY", repo.path)]
  let result = run_action(inputs, env)
  expect_exit("new Action invocation defaults to offline replay", result, 0)
  let markdown = @utf8.decode(@fs.read_file(summary).binary()[:])
  check(
    "summary reports scored cases without executable Markdown, commands or source",
    markdown.contains("### Policy tests passed") &&
    markdown.contains("| Current | no_secret_logging | 1/1 | — | 0/1 | — | — | 0 |") &&
    markdown.contains("Detection is untested.") &&
    markdown.contains("<summary>Full replay report</summary>") &&
    markdown.contains("1 scored") &&
    markdown.contains("\n    case ") &&
    !result.stdout.contains("##[") &&
    !markdown.contains("private code") &&
    !markdown.contains(dummy_key) &&
    !result.stdout.contains(dummy_key),
    clip(markdown),
  )
  repo.write(
    "candidate.json",
    config([rule([("thresholds", thresholds(0.99, 0.95))])]),
  )
  repo.write("cases.json", draft.stdout)
  repo.write("answers.json", saved.stdout)
  let explicit = inputs +
    [("MODE", "replay"), ("CASES", "cases.json"), ("ANSWERS", "answers.json")]
  let regression = run_action(explicit + [("CONFIG", "candidate.json")], env)
  expect_exit("the Action fails a decision regression", regression, 1)
  check(
    "workflow error points to the failed test",
    regression.stdout.contains("::error title=moongate::Policy tests failed") &&
    regression.stdout.contains("expected compliant, got review"),
    clip(regression.stdout),
  )
  repo.write(
    ".moongate.json",
    config([rule([("thresholds", thresholds(0.91, 0.8))])]),
  )
  let compared = run_action(explicit + [("AGAINST", base)], env)
  expect_exit("the Action compares policy and recorded answers", compared, 0)
  check(
    "candidate comes from the workspace",
    compared.stdout.contains("min_probability 0.9 -> 0.91") &&
    compared.stdout.contains("| Previous | no_secret_logging") &&
    compared.stdout.contains("Previous:"),
    clip(compared.stdout),
  )
  let local_result = run_action(
    explicit + [("BASELINE", "candidate.json")],
    env,
  )
  expect_exit("Action also accepts a local baseline", local_result, 0)
  check(
    "Action exposes the paired improvement",
    local_result.stdout.contains("1 improved"),
    clip(local_result.stdout),
  )
  repo.write("answers.json", "{}")
  let incomplete = run_action(explicit, env)
  expect_exit("invalid recordings fail the job", incomplete, 2)
  check(
    "workflow names incomplete tests",
    incomplete.stdout.contains("Policy tests incomplete"),
    clip(incomplete.stdout),
  )
  for
    args in [
      [("MODE", "typo")],
      [("MODE", "replay"), ("HEAD", head), ("BASE", base)],
      [("MODE", "replay"), ("API-KEY", dummy_key)],
      [("MODE", "replay"), ("GITHUB-TOKEN", dummy_key)],
      [
        ("MODE", "check"),
        ("BASE", base),
        ("HEAD", head),
        ("CASES", "cases.json"),
      ],
    ] {
    let rejected = run_action(inputs + args, env)
    expect_exit(
      "invalid modes and mixed inputs fail before either evaluation", rejected, 2,
    )
    check(
      "no rejected credential is printed",
      !rejected.stdout.contains(dummy_key),
      clip(rejected.stdout),
    )
  }
  check(
    "the Action never called an API for replay",
    fixture.requests.length() == before,
    fixture.requests.length().to_string(),
  )
}
