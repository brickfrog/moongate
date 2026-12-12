///|
pub(all) struct CheckOptions {
  base : String
  head : String
  config_path : String
  config_ref : String?
}

///|
/// Evaluation consumes the exact same serialized batches that 'plan' shows.
/// The result array follows rule order, even for interleaved batches.
pub async fn check(options : CheckOptions) -> @core.Report {
  let prepared = plan(options)
  let responses : Array[Result[@core.JevResponse, String]] = []
  let errors = prepared.errors.copy()
  for batch in prepared.batches {
    if !errors.is_empty() {
      responses.push(Err("Not evaluated: an earlier batch failed."))
      continue
    }
    try evaluate_batch(prepared.model, batch) catch {
      err => {
        let message = @core.safe_message(err)
        errors.push(message)
        responses.push(Err(message))
      }
    } noraise {
      response => responses.push(Ok(response))
    }
  }
  let results : Array[@core.RuleResult] = []
  for item in prepared.items {
    let rule = item.rule
    let result : @core.RuleResult = {
      id: rule.id,
      status: @core.StatusNotApplicable,
      severity: rule.severity,
      source: rule.source,
      message: rule.message,
      paths: item.paths,
      model: None,
      answer: None,
      detail: None,
    }
    match item.route {
      Skip => results.push(result)
      Unavailable(detail) =>
        results.push({
          ..result,
          status: @core.StatusError,
          detail: Some(detail),
        })
      Ready(index) =>
        match responses[index] {
          Err(detail) =>
            results.push({
              ..result,
              status: @core.StatusError,
              detail: Some(detail),
            })
          Ok(response) => {
            let answer = response.answers[rule.id]
            let status = match @core.decide(rule, answer) {
              @core.DecideViolation => @core.StatusViolation
              @core.DecideCompliant => @core.StatusCompliant
              @core.DecideReview => @core.StatusReview
            }
            results.push({
              ..result,
              status,
              model: Some(response.model),
              answer: Some(answer),
              detail: if status == @core.StatusReview {
                Some(review_reason(rule, answer))
              } else {
                None
              },
            })
          }
        }
    }
  }
  {
    base: prepared.base,
    head: prepared.head,
    merge_base: prepared.merge_base,
    config_ref: prepared.config_ref,
    requested_model: prepared.model,
    results,
    errors,
  }
}

///|
/// Reads a working-tree configuration file.
pub async fn read_local_config(path : String) -> String {
  read_local_text(path, "Configuration")
}

///|
async fn read_local_text(
  path : String,
  what : String,
  limit? : Int = @core.max_config_bytes,
) -> String {
  let kind = (@host.current().path_kind)(path)
  if kind is @host.Missing {
    raise @core.GateError("\{what} '\{@core.sanitize_line(path)}' not found.")
  }
  if !(kind is @host.Regular) {
    raise @core.GateError(
      "\{what} '\{@core.sanitize_line(path)}' is not a regular file.",
    )
  }
  let size = (@host.current().file_size)(path)
  if size > limit.to_int64() {
    raise @core.GateError("\{what} exceeds the \{limit / 1048576} MiB limit.")
  }
  let data = (@host.current().read_file)(path)
  @utf8.decode(data[:]) catch {
    _ => raise @core.GateError("\{what} is not valid UTF-8.")
  }
}

///|
/// Validates a configuration file without touching Git or the network.
pub async fn validate_config(path : String) -> @core.Config {
  @core.parse_config(read_local_config(path))
}

///|
fn review_reason(rule : @core.Rule, answer : @core.ChoiceAnswer) -> String {
  if answer.choice == @core.label_insufficient {
    return "The supplied evidence did not settle this rule."
  }
  let limits = rule.thresholds
  let reasons : Array[String] = []
  if answer.probability_of(answer.choice) < limits.min_probability {
    reasons.push("probability below \{limits.min_probability}")
  }
  if answer.confidence < limits.min_confidence {
    reasons.push("confidence below \{limits.min_confidence}")
  }
  "The answer needs review (" + reasons.join(" and ") + ")."
}
