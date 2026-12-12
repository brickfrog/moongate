///|
let max_answers_bytes : Int = 8 * 1024 * 1024

///|
async fn load_answers(path : String) -> @core.Recordings {
  @core.parse_recordings(
    read_local_text(path, "Answers file", limit=max_answers_bytes),
  )
}

///|
async fn load_policy(
  path : String,
  ref_name : String?,
) -> (@core.Config, String?) {
  let (text, oid) = match ref_name {
    None => (read_local_config(path), None)
    Some(name) => {
      let oid = resolve_commit(name, "config ref")
      (config_from_commit(oid, path), Some(oid))
    }
  }
  (@core.parse_config(text), oid)
}

///|
async fn load_suite(
  path : String,
  policy : @core.Config,
  comparison? : Bool = false,
) -> @core.CaseSuite {
  let suite = @core.parse_suite(
    read_local_text(path, "Cases file"),
    comparison~,
  )
  if suite.has_outcomes() {
    @core.require_pinned(policy.model)
  }
  suite
}

///|
fn policy_issues(
  suite : @core.CaseSuite,
  policy : @core.Config,
) -> Array[String] {
  let issues = []
  if !suite.require_coverage.is_empty() && policy.rules.is_empty() {
    issues.push("Coverage was requested but the candidate has no rules.")
  }
  for rule in policy.rules {
    if suite.advisory_only && rule.severity == @core.Blocking {
      issues.push(
        "\{rule.id} is blocking but this suite requires advisory rules.",
      )
    }
    // Check the labels independently of model output. Scope assertions and
    // per-run scoring will separately verify that each example actually works.
    for kind in suite.require_coverage {
      let covered = suite.cases.any(fn(entry) {
        if kind == "scope" {
          entry.expect is Some(scope) && scope.contains(rule.id)
        } else {
          entry.outcomes.get(rule.id) is Some(outcome) &&
          outcome.label() == kind
        }
      })
      if !covered {
        issues.push("\{rule.id} has no required '\{kind}' example.")
      }
    }
  }
  issues
}

///|
/// Resolve aliases before detecting duplicate labels. One human judgment on
/// one committed change should count once even if its refs have many names.
async fn resolve_case(
  entry : @core.ReplayCase,
  seen : Map[String, String],
) -> (String, String, String, Array[ChangeRecord]) {
  try {
    let base = resolve_commit(entry.base, "base")
    let head = resolve_commit(entry.head, "head")
    let mb = merge_base(base, head)
    for id, _ in entry.outcomes {
      let key = mb + ":" + head + ":" + id
      if seen.get(key) is Some(previous) {
        raise @core.GateError(
          "Rule '\{id}' already has an outcome on this change in '\{previous}'. Use runs for repeated answers.",
        )
      }
      seen[key] = entry.id
    }
    (base, head, mb, raw_changes(mb, head))
  } catch {
    err =>
      raise @core.GateError("Case '\{entry.id}': \{@core.safe_message(err)}")
  }
}

///|
/// Build an editable manifest. The planner supplies only paths and immutable
/// commits. A person supplies any desired outcomes separately.
pub async fn make_case(
  options : CheckOptions,
  id : String,
  labels : Array[String],
  from_path : String?,
) -> String {
  let prepared = plan(options)
  let snapshot = prepared.snapshot()
  if !snapshot.errors.is_empty() {
    raise @core.GateError(
      "Cannot capture incomplete evidence. " + snapshot.errors.join(" "),
    )
  }
  let outcomes : Map[String, @core.Decision] = Map([])
  for label in labels {
    guard label.split_once("=") is Some((name, value)) else {
      raise @core.GateError(
        "Use --label RULE=violation, RULE=compliant or RULE=review.",
      )
    }
    let rule = name.to_owned()
    if !snapshot.scope.contains(rule) {
      raise @core.GateError(
        "Rule '\{@core.sanitize_line(rule)}' did not match. Check the plan before labeling it.",
      )
    }
    if outcomes.contains(rule) {
      raise @core.GateError("Duplicate label for '\{rule}'.")
    }
    outcomes[rule] = @core.parse_outcome(value.to_owned())
  }
  let expect : Map[String, Json] = Map([])
  for rule, scope in snapshot.scope {
    let fields : Map[String, Json] = {
      "paths": scope.paths.to_json(),
      "context": scope.context.to_json(),
    }
    if outcomes.get(rule) is Some(outcome) {
      fields["outcome"] = outcome.label().to_json()
    }
    expect[rule] = Json::object(fields)
  }
  let root : Json = match from_path {
    None => { "version": 1, "advisory_only": true, "cases": [] }
    Some(path) =>
      @core.parse_strict(read_local_text(path, "Cases file"), "cases file")
  }
  guard root is Json::Object(obj) &&
    obj.get("cases") is Some(Json::Array(entries)) else {
    raise @core.GateError("Expected a cases file with a 'cases' array.")
  }
  entries.push({
    "id": id.to_json(),
    "base": json_ref(prepared.base),
    "head": json_ref(prepared.head),
    "expect": Json::object(expect),
  })
  let text = root.stringify(indent=2) + "\n"
  if @utf8.encode(text).length() > @core.max_config_bytes {
    raise @core.GateError("Cases file exceeds the 1 MiB limit.")
  }
  let suite = @core.parse_suite(text, comparison=false)
  if suite.has_outcomes() {
    @core.require_pinned(prepared.model)
  }
  for prior in suite.cases {
    if prior.id != id &&
      Some(prior.base) == prepared.base &&
      Some(prior.head) == prepared.head {
      for rule, _ in outcomes {
        if prior.outcomes.contains(rule) {
          raise @core.GateError(
            "Rule '\{rule}' already has an outcome on this change in '\{prior.id}'. Use runs for repeated answers.",
          )
        }
      }
    }
  }
  text
}
