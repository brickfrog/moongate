///|
pub(all) struct RecordOptions {
  cases_path : String
  config_path : String
  config_ref : String?
  reuse_path : String?
  max_requests : Int?
  json_preview : Bool
}

///|
pub(all) struct RecordReport {
  output : String
  error : String?
}

///|
priv struct RecordingRequest {
  case_id : String
  sha256 : String
  rules : Array[String]
  scope : @core.Scope
  bytes : Int
  reused : Int
  needed : Int
} derive(ToJson)

///|
priv struct RecordingPlan {
  requests : Array[RecordingRequest]
  digests : Map[String, Unit]
  pending : Array[(Batch, RecordingRequest)]
  mut needed : Int
  mut output_budget : Int
}

///|
/// Bound the resulting answers file before spending anything. For each
/// question allow for the longest choice, four doubles and JSON framing.
fn RecordingPlan::reserve(
  self : RecordingPlan,
  batch : Batch,
  model : String,
  count : Int,
) -> Unit raise {
  let mut per_run = 128 + json_bytes(model.to_json())
  for id in batch.ids {
    per_run += id.length() + 320
  }
  if count > (max_answers_bytes - self.output_budget - 100) / per_run {
    raise @core.GateError(
      "Recordings may exceed the 8 MiB limit. Split the suite or reduce runs.",
    )
  }
  self.output_budget += 100 + count * per_run
  self.needed += count
}

///|
fn RecordingPlan::add_case(
  self : RecordingPlan,
  entry : @core.ReplayCase,
  prepared : Plan,
  answers : @core.Recordings,
  runs : Int,
  save_body : Bool,
) -> Unit raise {
  let snapshot = prepared.snapshot()
  if !snapshot.errors.is_empty() {
    raise @core.GateError("Case '\{entry.id}': \{snapshot.errors.join(" ")}")
  }
  let changes = scope_diff(entry.expect.unwrap(), snapshot.scope)
  if !changes.is_empty() {
    raise @core.GateError(
      "Case '\{entry.id}' scope mismatch: \{changes.join(", ")}. Review the plan first.",
    )
  }
  for batch in prepared.batches {
    guard batch.ids.any(fn(id) { entry.outcomes.contains(id) }) else {
      continue
    }
    // A digest includes the change and rule IDs. resolve_case rejects
    // duplicate labels, but two cases can label different batch members.
    let sha256 = batch.digest()
    if self.digests.contains(sha256) {
      continue
    }
    self.digests[sha256] = ()
    let saved = answers.by_digest.get(sha256).unwrap_or([])
    if !saved.is_empty() {
      saved[0].validate_batch(prepared.model, batch.ids)
    }
    let reused = saved.length()
    let needed = if reused < runs { runs - reused } else { 0 }
    let request : RecordingRequest = {
      case_id: entry.id,
      sha256,
      rules: batch.ids,
      scope: snapshot.scope[batch.ids[0]],
      bytes: batch.bytes,
      reused,
      needed,
    }
    self.requests.push(request)
    if needed > 0 {
      self.reserve(batch, prepared.model, needed)
      if save_body {
        self.pending.push((batch, request))
      }
    }
  }
}

///|
fn RecordingPlan::preview(
  self : RecordingPlan,
  model : String,
  json : Bool,
) -> String {
  if json {
    return Json::object({
        "kind": "record_preview",
        "schema_version": 1,
        "model": model.to_json(),
        "requests": self.requests.to_json(),
        "needed": self.needed.to_json(),
      }).stringify() +
      "\n"
  }
  let out = StringBuilder()
  out.write_string("Recording plan for \{model}\n")
  for request in self.requests {
    out.write_string(
      "  \{request.case_id} (\{request.rules.join(", ")}): \{request.bytes} bytes, \{request.reused} saved, \{request.needed} needed\n",
    )
    out.write_string("    sha256 \{request.sha256}\n")
    for path in request.scope.paths {
      out.write_string("    patch    \{@core.sanitize_line(path)}\n")
    }
    for path in request.scope.context {
      out.write_string("    context  \{@core.sanitize_line(path)}\n")
    }
  }
  out.write_string("Planned requests: \{self.needed}. No API calls.\n")
  out.write_string(
    "To write answers to stdout, add --max-requests \{self.needed} and redirect to a new file.\n",
  )
  out.to_string()
}

///|
/// All cases, policy limits and reuse inputs are checked before the first
/// request. Without a cap this is an offline preview, even with a key set.
pub async fn record(options : RecordOptions) -> RecordReport {
  assert_repo_root()
  let (policy, _) = load_policy(options.config_path, options.config_ref)
  let suite = load_suite(options.cases_path, policy)
  if !suite.has_outcomes() {
    raise @core.GateError(
      "No labeled outcomes. Add a case with --label RULE=violation, RULE=compliant or RULE=review.",
    )
  }
  let issues = policy_issues(suite, policy)
  if !issues.is_empty() {
    raise @core.GateError(issues.join(" "))
  }
  let answers : @core.Recordings = match options.reuse_path {
    Some(path) => load_answers(path)
    None => { by_digest: Map([]), }
  }
  let plan : RecordingPlan = {
    requests: [],
    digests: Map([]),
    pending: [],
    needed: 0,
    output_budget: @utf8.encode(answers.render()).length(),
  }
  if plan.output_budget > max_answers_bytes {
    raise @core.GateError("Formatted answers exceed the 8 MiB limit.")
  }
  let seen = Map([])
  for entry in suite.cases {
    let (base, head, mb, records) = resolve_case(entry, seen)
    let prepared = Plan::new()
    prepared.select(policy, base, head, mb, records)
    plan.add_case(
      entry,
      prepared,
      answers,
      suite.runs,
      options.max_requests is Some(_),
    )
  }
  guard options.max_requests is Some(cap) else {
    return {
      output: plan.preview(policy.model, options.json_preview),
      error: None,
    }
  }
  if cap < plan.needed {
    raise @core.GateError(
      "Need \{plan.needed} requests, exceeding --max-requests \{cap}. No API calls.",
    )
  }
  let mut completed = 0
  for (batch, request) in plan.pending {
    let saved = answers.by_digest.get(request.sha256).unwrap_or([])
    for i = 0; i < request.needed; i = i + 1 {
      let response = evaluate_batch(policy.model, batch) catch {
        err => {
          // Preserve finished work so the next attempt can use --reuse.
          // An incomplete suite still fails replay.
          let partial = if completed > 0 { answers.render() } else { "" }
          let hint = if completed > 0 {
            " Partial answers on stdout. Resume with --reuse."
          } else {
            ""
          }
          return {
            output: partial,
            error: Some(
              "Recording '\{request.case_id}' failed after \{completed} of \{plan.needed} requests completed. \{@core.safe_message(err)}\{hint}",
            ),
          }
        }
      }
      saved.push(response)
      answers.by_digest[request.sha256] = saved
      completed += 1
    }
  }
  { output: answers.render(), error: None, }
}
