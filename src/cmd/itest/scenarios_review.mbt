///|
/// Uncertainty and cross-file results belong in the summary. No rule chose
/// the first path as an offending location.
async fn test_review_summary(fixture : Fixture) -> Unit {
  let repo = new_repo()
  repo.write(
    ".moongate.json",
    config([
      rule([("id", "multi"), ("message", "Check the two handlers.")]),
      rule([("id", "low"), ("message", "UNWARRANTED FINDING")]),
      rule([("id", "unknown"), ("message", "UNWARRANTED FINDING")]),
      rule([
        ("id", "unavailable"),
        ("context", strings(["absent.md"])),
        ("message", "UNWARRANTED FINDING"),
      ]),
    ]),
  )
  let base = repo.commit("base")
  repo.write("src/a.py", "x\n")
  repo.write("src/b.py", "y\n")
  let head = repo.commit("head")
  let uncertain = answer(
    "compliant",
    [("violation", 0.13), ("compliant", 0.87), ("insufficient_evidence", 0.0)],
    0.79,
  )
  let replies = response([
    ("multi", decisive("violation")),
    ("low", uncertain),
    ("unknown", decisive("insufficient_evidence")),
  ])
  fixture.queue_json(replies)
  let plain = run_cli(
    repo,
    ["check", "--base", base],
    base_url=Some(fixture.origin),
  )
  expect_exit("review remains advisory", plain, 0)
  check(
    "local output explains each decision without repeating unconfirmed findings",
    plain.stdout.contains("Check the two handlers.") &&
    plain.stdout.contains("probability below 0.9") &&
    plain.stdout.contains("confidence below 0.8") &&
    plain.stdout.contains("did not settle this rule") &&
    plain.stdout.contains("absent.md") &&
    !plain.stdout.contains("UNWARRANTED"),
    clip(plain.stdout),
  )
  if action_entry.val.is_empty() {
    return
  }
  fixture.queue_json(replies)
  fixture.queue_json({ "id": 6 })
  let proc = run_action(
    [
      ("BASE", base),
      ("HEAD", head),
      ("REPOSITORY", repo.path),
      ("API-KEY", dummy_key),
      ("GITHUB-TOKEN", "ghs_dummy_token"),
    ],
    [
      ("TYPESAFE_BASE_URL", fixture.origin),
      ("GITHUB_API_URL", fixture.origin),
      ("GITHUB_REPOSITORY", "owner/repo"),
    ],
  )
  expect_exit("review summary is advisory", proc, 0)
  let output = field(fixture.last().body, "output")
  let summary = text_of(field(output, "summary"))
  check(
    "no arbitrary location or unconfirmed accusation",
    array_of(field(output, "annotations")).is_empty() &&
    !summary.contains("UNWARRANTED") &&
    !proc.stdout.contains("UNWARRANTED"),
    clip(output.stringify()),
  )
  check(
    "summary shows scope, actual answer and separate reasons",
    summary.contains("multi [violation] Check the two handlers.") &&
    summary.contains("src/a.py, src/b.py") &&
    summary.contains("low [needs review]") &&
    summary.contains("Model answer: compliant") &&
    summary.contains("probability below 0.9") &&
    summary.contains("confidence below 0.8") &&
    summary.contains("did not settle this rule") &&
    summary.contains("unavailable [not evaluated]") &&
    summary.contains("absent.md"),
    clip(summary),
  )
}
