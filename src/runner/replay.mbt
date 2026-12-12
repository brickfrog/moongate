///|
/// A replay uses one or two fixed policies across a list of committed changes.
/// Policy comparisons use identical commits and a shared set of recordings.
pub(all) struct ReplayOptions {
  cases_path : String
  config_path : String
  config_ref : String?
  against : String?
}

///|
pub(all) struct ReplayReport {
  text : String
  json : Json
  exit_code : Int
}

///|
priv struct Snapshot {
  scope : Map[String, @core.Scope]
  requests : Int
  bytes : Int
  errors : Array[String]
} derive(ToJson)

///|
fn Plan::snapshot(self : Plan) -> Snapshot {
  let scope : Map[String, @core.Scope] = Map([])
  let errors = self.errors.copy()
  for item in self.items {
    match item.route {
      Skip => ()
      Unavailable(reason) => errors.push("\{item.rule.id}: \{reason}")
      Ready(_) => {
        let paths = item.paths.copy()
        paths.sort()
        let context = item.rule.context.copy()
        context.sort()
        scope[item.rule.id] = { paths, context, }
      }
    }
  }
  let mut bytes = 0
  for batch in self.batches {
    bytes += batch.bytes
  }
  { scope, requests: self.batches.length(), bytes, errors, }
}

///|
/// Compare literal filenames, not globs. Report newly sent and missing paths
/// separately, including a patch path that becomes full-file context.
fn scope_diff(
  before : Map[String, @core.Scope],
  after : Map[String, @core.Scope],
) -> Array[String] {
  let lines : Array[String] = []
  let removed = fn(
    left : Map[String, @core.Scope],
    right : Map[String, @core.Scope],
    sign : String,
  ) {
    for id, scope in left {
      let other = right.get(id).unwrap_or({ paths: [], context: [], })
      let diff = fn(key : String, old : Array[String], new : Array[String]) {
        // Both sides are sorted. Preserve multiplicity for repeated context.
        let mut i = 0
        for path in old {
          while i < new.length() && new[i] < path {
            i += 1
          }
          if i < new.length() && new[i] == path {
            i += 1
          } else {
            lines.push("\{sign} \{id} \{key} \{@core.sanitize_line(path)}")
          }
        }
      }
      diff("patch", scope.paths, other.paths)
      diff("context", scope.context, other.context)
    }
  }
  removed(before, after, "-")
  removed(after, before, "+")
  lines
}

///|
fn same_requests(a : Plan, b : Plan) -> Bool {
  if a.batches.length() != b.batches.length() {
    return false
  }
  for i, batch in a.batches {
    if batch.body != b.batches[i].body {
      return false
    }
  }
  true
}

///|
priv struct Totals {
  mut applicable : Int
  mut requests : Int
  mut bytes : Int64
  mut incomplete : Int
}

///|
fn request_count(n : Int) -> String {
  if n == 1 {
    "1 request"
  } else {
    "\{n} requests"
  }
}

///|
fn Totals::new() -> Totals {
  { applicable: 0, requests: 0, bytes: 0L, incomplete: 0, }
}

///|
fn Totals::add(self : Totals, value : Snapshot) -> Unit {
  if value.requests > 0 {
    self.applicable += 1
  }
  if !value.errors.is_empty() {
    self.incomplete += 1
  }
  self.requests += value.requests
  self.bytes += value.bytes.to_int64()
}

///|
fn Totals::json(self : Totals) -> Json {
  Json::object({
    "applicable": self.applicable.to_json(),
    "requests": self.requests.to_json(),
    "bytes": self.bytes.to_double().to_json(),
    "incomplete": self.incomplete.to_json(),
  })
}

///|
fn Totals::describe(self : Totals) -> String {
  "\{self.applicable} matched, \{request_count(self.requests)}, \{self.bytes} bytes, \{self.incomplete} incomplete"
}

///|
/// Selection alone cannot reveal a switch to blocking or a different cutoff.
/// Include routing values, but keep prompts, messages and source text private.
fn policy_diff(before : @core.Config, after : @core.Config) -> Array[String] {
  let changes = []
  if before.model != after.model {
    changes.push(
      "model \{@core.sanitize_line(before.model)} -> \{@core.sanitize_line(after.model)}",
    )
  }
  let previous : Map[String, @core.Rule] = Map([])
  for rule in before.rules {
    previous[rule.id] = rule
  }
  let mut added = false
  let mut reordered = false
  for i, rule in after.rules {
    let id = rule.id
    guard previous.get(id) is Some(old) else {
      added = true
      changes.push("\{id} added (\{rule.severity.label()})")
      continue
    }
    previous.remove(id)
    if i < before.rules.length() && before.rules[i].id != id {
      reordered = true
    }
    if rule.severity != old.severity {
      changes.push(
        "\{id} severity \{old.severity.label()} -> \{rule.severity.label()}",
      )
    }
    if rule.thresholds.min_probability != old.thresholds.min_probability {
      changes.push(
        "\{id} min_probability \{old.thresholds.min_probability} -> \{rule.thresholds.min_probability}",
      )
    }
    if rule.thresholds.min_confidence != old.thresholds.min_confidence {
      changes.push(
        "\{id} min_confidence \{old.thresholds.min_confidence} -> \{rule.thresholds.min_confidence}",
      )
    }
    for
      entry in [
        ("question", old.question != rule.question),
        ("globs", old.globs != rule.globs),
        ("exclude", old.exclude != rule.exclude),
        ("context", old.context != rule.context),
        ("message", old.message != rule.message),
        ("source", old.source != rule.source),
      ] {
      if entry.1 {
        changes.push("\{id} \{entry.0} changed")
      }
    }
  }
  for id, old in previous {
    changes.push("\{id} removed (\{old.severity.label()})")
  }
  if reordered && !added && previous.is_empty() {
    changes.push("rule order changed")
  }
  changes
}

///|
pub async fn replay(
  options : ReplayOptions,
  answers_path? : String,
  baseline_path? : String,
  require_expectations? : Bool = false,
  markdown? : Bool = false,
) -> ReplayReport {
  run_replay(
    options, answers_path, baseline_path, require_expectations, markdown,
  ) catch {
    err => {
      let error = @core.safe_message(err)
      {
        text: if markdown {
          "### \{markdown_status(2, 0)}\n\n" + code_block(error)
        } else {
          "ERROR: \{error}\n"
        },
        json: Json::object({
          "kind": "replay",
          "schema_version": 1,
          "exit_code": 2,
          "errors": [error].to_json(),
        }),
        exit_code: 2,
      }
    }
  }
}

///|
/// Resolve both policies and the recording store once for the whole suite.
priv struct ReplayInputs {
  policy : @core.Config
  config_ref : String?
  prior : @core.Config?
  against : String?
  suite : @core.CaseSuite
  answers : @core.Recordings
  violations : Array[String]
  policy_changes : Array[String]
}

///|
async fn load_replay_inputs(
  options : ReplayOptions,
  answers_path : String?,
  baseline_path : String?,
  require_expectations : Bool,
) -> ReplayInputs {
  if options.against is Some(_) && baseline_path is Some(_) {
    raise @core.GateError(
      "Choose one baseline with --against REF or --baseline PATH.",
    )
  }
  assert_repo_root()
  let (policy, config_ref) = load_policy(
    options.config_path,
    options.config_ref,
  )
  let suite = load_suite(
    options.cases_path,
    policy,
    comparison=!require_expectations &&
      (options.against is Some(_) || baseline_path is Some(_)),
  )
  let violations = policy_issues(suite, policy)
  let answers : @core.Recordings = match answers_path {
    Some(path) => load_answers(path)
    None => {
      let path = ".moongate.answers.json"
      if suite.has_outcomes() &&
        !((@host.current().path_kind)(path) is @host.Missing) {
        load_answers(path)
      } else {
        { by_digest: Map([]), }
      }
    }
  }
  let against = match options.against {
    Some(name) => Some(resolve_commit(name, "comparison ref"))
    None => None
  }
  let prior = match (against, baseline_path) {
    (Some(oid), _) =>
      Some(@core.parse_config(config_from_commit(oid, options.config_path)))
    (None, Some(path)) => Some(@core.parse_config(read_local_config(path)))
    (None, None) => None
  }
  let policy_changes = match prior {
    Some(previous) => policy_diff(previous, policy)
    None => []
  }
  {
    policy,
    config_ref,
    prior,
    against,
    suite,
    answers,
    violations,
    policy_changes,
  }
}

///|
/// The two policies see the same Git changes. Only candidate failures affect
/// the exit status. Keep the baseline totals separate for paired reporting.
priv struct ReplaySummary {
  total : Totals
  old : Totals
  scores : Map[String, RuleScore]
  previous_scores : Map[String, RuleScore]
  comparison : OutcomeComparison
  run_comparison : RunComparison
  mut asserted : Int
  mut mismatches : Int
  mut changed : Int
  mut missing : Int
  highlights : Array[String]?
}

///|
fn ReplaySummary::new(inputs : ReplayInputs, markdown : Bool) -> ReplaySummary {
  {
    total: Totals::new(),
    old: Totals::new(),
    scores: new_scores(inputs.policy),
    previous_scores: match inputs.prior {
      Some(previous) => new_scores(previous)
      None => Map([])
    },
    comparison: { compared: 0, improved: 0, regressed: 0, unscored: 0, },
    run_comparison: { compared: 0, changed: 0, improved: 0, regressed: 0, },
    asserted: 0,
    mismatches: 0,
    changed: 0,
    missing: 0,
    highlights: if markdown {
      Some(inputs.violations + inputs.policy_changes)
    } else {
      None
    },
  }
}

///|
async fn run_replay(
  options : ReplayOptions,
  answers_path : String?,
  baseline_path : String?,
  require_expectations : Bool,
  markdown : Bool,
) -> ReplayReport {
  let inputs = load_replay_inputs(
    options, answers_path, baseline_path, require_expectations,
  )
  let summary = ReplaySummary::new(inputs, markdown)
  let seen = Map([])
  let rows = []
  let out = StringBuilder()
  for change in inputs.policy_changes {
    out.write_string("policy \{change}\n")
  }
  for issue in inputs.violations {
    out.write_string("policy mismatch: \{issue}\n")
  }
  for entry in inputs.suite.cases {
    rows.push(summary.run_case(inputs, entry, seen, out))
  }
  summary.report(inputs, rows, out)
}

///|
async fn ReplaySummary::run_case(
  self : ReplaySummary,
  inputs : ReplayInputs,
  entry : @core.ReplayCase,
  seen : Map[String, String],
  out : StringBuilder,
) -> Json {
  let (base, head, mb, records) = resolve_case(entry, seen)
  let prepared = Plan::new()
  prepared.select(inputs.policy, base, head, mb, records)
  let current = prepared.snapshot()
  self.total.add(current)
  let issues = match entry.expect {
    None => []
    Some(expected) => {
      self.asserted += 1
      scope_diff(expected, current.scope)
    }
  }
  let results = prepared.assess(
    entry,
    current.scope,
    inputs.answers,
    inputs.suite.runs,
    self.scores,
  )
  let missed = []
  for id, result in results {
    if result.status == "missing_answers" {
      self.missing += 1
    } else if result.status == "mismatch" {
      missed.push(id)
    }
  }
  if !issues.is_empty() || !missed.is_empty() {
    self.mismatches += 1
  }
  let row : Map[String, Json] = {
    "id": entry.id.to_json(),
    "base": base.to_json(),
    "head": head.to_json(),
    "merge_base": mb.to_json(),
    "current": ToJson::to_json(current),
    "asserted": (entry.expect is Some(_)).to_json(),
    "mismatches": issues.to_json(),
    "outcome_mismatches": missed.to_json(),
    "outcomes": results.to_json(),
  }
  out.write_string(
    "case \{entry.id}: \{request_count(current.requests)}, \{current.bytes} bytes",
  )
  if inputs.prior is Some(previous) {
    let before = Plan::new()
    before.select(previous, base, head, mb, records)
    let baseline = before.snapshot()
    let then = before.assess(
      entry,
      baseline.scope,
      inputs.answers,
      inputs.suite.runs,
      self.previous_scores,
    )
    row["previous_outcomes"] = then.to_json()
    let run_changes = []
    for id, result in results {
      self.comparison.add(then[id], result)
      self.run_comparison.add(id, then[id], result, run_changes)
      if self.highlights is Some(highlights) &&
        then[id].sha256 != result.sha256 &&
        then[id].status != "matched" &&
        result.status == "matched" {
        highlights.push(
          "\{entry.id} / \{id}: \{then[id].summary()} -> \{result.summary()}",
        )
      }
    }
    row["run_changes"] = run_changes.to_json()
    self.old.add(baseline)
    let changes = scope_diff(baseline.scope, current.scope)
    let different = !same_requests(before, prepared)
    row["previous"] = ToJson::to_json(baseline)
    row["scope_changes"] = changes.to_json()
    row["requests_changed"] = different.to_json()
    if different {
      self.changed += 1
      out.write_string(
        " (was \{request_count(baseline.requests)}, \{baseline.bytes} bytes, request changed)",
      )
    }
    for delta in changes {
      out.write_string("\n  \{delta}")
    }
    for error in baseline.errors {
      out.write_string("\n  previous error: \{error}")
    }
    for id, result in then {
      if result.summary() != results[id].summary() {
        out.write_string("\n  \{id} previously: \{result.summary()}")
      }
    }
    for change in run_changes {
      let message = change.describe()
      out.write_string("\n  \{message}")
      if self.highlights is Some(highlights) {
        highlights.push("\{entry.id} / \{message}")
      }
    }
  }
  for id, result in results {
    result.describe(id, out)
    if self.highlights is Some(highlights) && result.status != "matched" {
      highlights.push(
        "\{entry.id} / \{id}: expected \{result.expected}, got \{result.summary()}",
      )
    }
  }
  for issue in issues {
    out.write_string("\n  mismatch: \{issue}")
    if self.highlights is Some(highlights) {
      highlights.push("\{entry.id} / scope mismatch: \{issue}")
    }
  }
  for error in current.errors {
    out.write_string("\n  error: \{error}")
    if self.highlights is Some(highlights) {
      highlights.push("\{entry.id} / error: \{error}")
    }
  }
  out.write_string("\n")
  Json::object(row)
}

///|
fn ReplaySummary::report(
  self : ReplaySummary,
  inputs : ReplayInputs,
  rows : Array[Json],
  out : StringBuilder,
) -> ReplayReport {
  let {
    policy,
    prior,
    against,
    config_ref,
    suite,
    violations,
    policy_changes,
    ..
  } = inputs
  let {
    total,
    old,
    scores,
    previous_scores,
    comparison,
    run_comparison,
    asserted,
    mismatches,
    changed,
    missing,
    highlights,
  } = self
  let exit_code = if total.incomplete > 0 || missing > 0 {
    2
  } else if mismatches > 0 || !violations.is_empty() {
    1
  } else {
    0
  }
  let json : Map[String, Json] = {
    "schema_version": 1,
    "kind": "replay",
    "cases": Json::array(rows),
    "config_ref": json_ref(config_ref),
    "model": policy.model.to_json(),
    "current": total.json(),
    "asserted": asserted.to_json(),
    "mismatches": mismatches.to_json(),
    "policy_mismatches": violations.to_json(),
    "require_coverage": suite.require_coverage.to_json(),
    "advisory_only": suite.advisory_only.to_json(),
    "minimum_runs": suite.runs.to_json(),
    "missing_answers": missing.to_json(),
    "scores": scores.to_json(),
    "exit_code": exit_code.to_json(),
    "errors": Json::array([]),
  }
  if prior is Some(previous) {
    json["against"] = json_ref(against)
    json["baseline_source"] = if against is Some(_) { "commit" } else { "file" }
    json["outcome_comparison"] = ToJson::to_json(comparison)
    json["run_comparison"] = ToJson::to_json(run_comparison)
    json["previous_model"] = previous.model.to_json()
    json["previous"] = old.json()
    json["previous_scores"] = previous_scores.to_json()
    json["policy_changed"] = (previous != policy).to_json()
    json["policy_changes"] = policy_changes.to_json()
    json["changed_cases"] = changed.to_json()
    out.write_string("Previous: \{old.describe()}\n")
    for id, score in previous_scores {
      score.describe(id, out)
    }
    out.write_string("Cases with changed requests: \{changed}.\n")
    if suite.has_outcomes() {
      out.write_string(
        "Outcome tests: \{comparison.compared} compared, \{comparison.improved} improved, \{comparison.regressed} regressed, \{comparison.unscored} without scores on both sides.\n",
      )
      if run_comparison.compared > 0 {
        out.write_string(run_comparison.describe() + "\n")
      }
    }
    if previous != policy && changed == 0 {
      out.write_string("Policy changed without changing any sampled request.\n")
    }
  }
  out.write_string("Current: \{total.describe()}\n")
  for id, score in scores {
    score.describe(id, out)
  }
  if !suite.has_outcomes() {
    out.write_string("Scope only. No expected outcomes were supplied.\n")
  }
  if missing > 0 {
    out.write_string(
      "Missing or incomplete recordings for \{missing} expected decisions. Preview requests with 'moongate record' and use --reuse to retain prior answers.\n",
    )
  }
  let status = match exit_code {
    0 => if asserted == 0 { "Compared" } else { "Passed" }
    1 => "Failed"
    _ => "Incomplete"
  }
  out.write_string(
    "\{status}. Cases: \{rows.length()} total, \{asserted} asserted, \{mismatches} mismatched. Policy mismatches: \{violations.length()}. No API calls.\n",
  )
  let log = out.to_string()
  let text = match highlights {
    Some(lines) =>
      self.markdown(exit_code, rows.length(), prior is Some(_), lines, log)
    None => log
  }
  { text, json: Json::object(json), exit_code, }
}
