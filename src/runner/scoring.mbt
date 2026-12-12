///|
/// One scored case can have several observations. Never let repetition inflate
/// the number of independent examples, or hide a regression in a majority vote.
priv struct Observation {
  choice : String
  probability : Double
  confidence : Double
  decision : String
  reason : String?
} derive(ToJson)

///|
priv struct Assessment {
  expected : String
  sha256 : String?
  runs : Array[Observation]
  status : String
  unstable : Bool
  detail : String?
} derive(ToJson)

///|
/// Never credit a new policy for an improvement if the baseline was missing
/// responses, lacked the rule or could not prepare the evidence.
priv struct OutcomeComparison {
  mut compared : Int
  mut improved : Int
  mut regressed : Int
  mut unscored : Int
} derive(ToJson)

///|
fn OutcomeComparison::add(
  self : OutcomeComparison,
  before : Assessment,
  after : Assessment,
) -> Unit {
  if before.runs.is_empty() || after.runs.is_empty() {
    self.unscored += 1
    return
  }
  self.compared += 1
  if before.status == "mismatch" && after.status == "matched" {
    self.improved += 1
  } else if before.status == "matched" && after.status == "mismatch" {
    self.regressed += 1
  }
}

///|
/// A cutoff edit can change individual decisions even when the example still
/// fails overall. Pair by run number only within one shared recording.
priv struct RunComparison {
  mut compared : Int
  mut changed : Int
  mut improved : Int
  mut regressed : Int
} derive(ToJson)

///|
priv struct RunChange {
  rule : String
  run : Int
  previous : String
  current : String
  expected : String
  probability : Double
  confidence : Double
} derive(ToJson)

///|
fn RunComparison::add(
  self : RunComparison,
  rule : String,
  before : Assessment,
  after : Assessment,
  changes : Array[RunChange],
) -> Unit {
  if before.sha256 is None ||
    before.sha256 != after.sha256 ||
    before.runs.length() != after.runs.length() {
    return
  }
  for i, answer in after.runs {
    let previous = before.runs[i].decision
    let current = answer.decision
    self.compared += 1
    guard previous != current else { continue }
    self.changed += 1
    if current == after.expected {
      self.improved += 1
    } else if previous == after.expected {
      self.regressed += 1
    }
    changes.push({
      rule,
      run: i + 1,
      previous,
      current,
      expected: after.expected,
      probability: answer.probability,
      confidence: answer.confidence,
    })
  }
}

///|
fn RunChange::describe(self : RunChange) -> String {
  "\{self.rule} run \{self.run}: \{self.previous} -> \{self.current} (expected \{self.expected}, p=\{self.probability}, confidence=\{self.confidence})"
}

///|
fn RunComparison::describe(self : RunComparison) -> String {
  "Same recorded answers: \{self.changed}/\{self.compared} decisions changed, \{self.improved} improved, \{self.regressed} regressed."
}

///|
fn Assessment::summary(self : Assessment) -> String {
  if self.detail is Some(message) {
    return message
  }
  if self.unstable {
    let outcomes = self.runs.map(fn(run) { run.decision })
    return outcomes.join(" / ") + " (unstable)"
  }
  if self.runs.length() == 1 {
    return self.runs[0].decision
  }
  "\{self.runs[0].decision} (\{self.runs.length()} runs)"
}

///|
fn Assessment::describe(
  self : Assessment,
  id : String,
  out : StringBuilder,
) -> Unit {
  out.write_string("\n  \{id} expected \{self.expected}, got \{self.summary()}")
  if self.status == "mismatch" {
    for i, run in self.runs {
      if run.decision != self.expected {
        out.write_string(
          "\n    run \{i + 1}: \{run.choice} p=\{run.probability}, confidence=\{run.confidence} -> \{run.decision}",
        )
        if run.reason is Some(reason) {
          out.write_string(". \{reason}")
        }
      }
    }
  }
}

///|
/// Only fully scored cases contribute to the catch, interruption and review
/// denominators. An unavailable example is always counted separately.
priv struct RuleScore {
  thresholds : @core.ThresholdEvidence
  mut selected : Int
  mut scope_matched : Int
  mut unscored : Int
  mut scored : Int
  mut runs : Int
  mut mismatched : Int
  mut repeated : Int
  mut unstable : Int
  mut violations : Int
  mut caught : Int
  mut wrong_passes : Int
  mut clean : Int
  mut interrupted : Int
  mut false_alarms : Int
  mut review : Int
  mut sent_to_review : Int
  mut insufficient_evidence : Int
} derive(ToJson)

///|
fn RuleScore::new() -> RuleScore {
  {
    thresholds: @core.ThresholdEvidence::new(),
    selected: 0,
    scope_matched: 0,
    unscored: 0,
    scored: 0,
    runs: 0,
    mismatched: 0,
    repeated: 0,
    unstable: 0,
    violations: 0,
    caught: 0,
    wrong_passes: 0,
    clean: 0,
    interrupted: 0,
    false_alarms: 0,
    review: 0,
    sent_to_review: 0,
    insufficient_evidence: 0,
  }
}

///|
fn RuleScore::add(self : RuleScore, result : Assessment) -> Unit {
  if result.runs.is_empty() {
    self.unscored += 1
    return
  }
  self.scored += 1
  self.runs += result.runs.length()
  if result.runs.length() > 1 {
    self.repeated += 1
  }
  let matched = result.status == "matched"
  if !matched {
    self.mismatched += 1
  }
  if result.unstable {
    self.unstable += 1
  }
  if result.runs.any(fn(o) { o.choice == @core.label_insufficient }) {
    self.insufficient_evidence += 1
  }
  match result.expected {
    "violation" => {
      self.violations += 1
      if matched {
        self.caught += 1
      }
      if result.runs.any(fn(o) { o.decision == "compliant" }) {
        self.wrong_passes += 1
      }
    }
    "compliant" => {
      self.clean += 1
      if !matched {
        self.interrupted += 1
      }
      if result.runs.any(fn(o) { o.decision == "violation" }) {
        self.false_alarms += 1
      }
    }
    _ => {
      self.review += 1
      if matched {
        self.sent_to_review += 1
      }
    }
  }
}

///|
fn RuleScore::describe(
  self : RuleScore,
  id : String,
  out : StringBuilder,
) -> Unit {
  out.write_string(
    "  \{id}: selected on \{self.selected} changes, \{self.scope_matched} exact scope matches\n",
  )
  if self.scored == 0 && self.unscored == 0 {
    if self.selected == 0 {
      out.write_string(
        "    No matching change. Check the globs or add an example.\n",
      )
    } else {
      out.write_string("    No labeled outcomes for this rule.\n")
    }
    return
  }
  let runs = if self.runs == 1 { "1 run" } else { "\{self.runs} runs" }
  out.write_string(
    "    \{self.scored} scored, \{self.unscored} unscored, \{runs}, \{self.mismatched} mismatched, \{self.unstable} unstable\n",
  )
  if self.violations == 0 {
    out.write_string(
      "    No scored violation. Add a known mistake to test detection.\n",
    )
  } else {
    out.write_string(
      "    Known violations caught on every run: \{self.caught}/\{self.violations}. Incorrect passes on at least one run: \{self.wrong_passes}.\n",
    )
  }
  if self.clean == 0 {
    out.write_string(
      "    No scored clean change. Add a fix or a near miss to test false alarms.\n",
    )
  } else {
    out.write_string(
      "    Clean changes interrupted: \{self.interrupted}/\{self.clean}. False alarms: \{self.false_alarms}.\n",
    )
  }
  if self.review > 0 {
    out.write_string(
      "    Ambiguous changes sent to review on every run: \{self.sent_to_review}/\{self.review}.\n",
    )
  }
  if self.insufficient_evidence > 0 {
    out.write_string(
      "    Cases where Jev reported insufficient evidence: \{self.insufficient_evidence}.\n",
    )
  }
  if self.mismatched > 0 {
    if self.thresholds.conflict() is Some(reason) {
      out.write_string("    Thresholds alone cannot resolve this. \{reason}\n")
    } else if self.violations > 0 &&
      self.clean > 0 &&
      self.thresholds.strictest() is Some(limits) {
      out.write_string(
        "    The strictest cutoffs fitting these runs are \{limits.min_probability} probability and \{limits.min_confidence} confidence. Test on new cases before changing policy.\n",
      )
    }
  }
  if self.scored > 0 && self.repeated == 0 {
    out.write_string("    One run per case. Repeatability is unknown.\n")
  } else if self.repeated < self.scored {
    out.write_string(
      "    Repeatability was tested on \{self.repeated}/\{self.scored} scored examples.\n",
    )
  }
}

///|
fn new_scores(policy : @core.Config) -> Map[String, RuleScore] {
  let scores : Map[String, RuleScore] = Map([])
  for rule in policy.rules {
    scores[rule.id] = RuleScore::new()
  }
  scores
}

///|
fn score_batch(
  rule : @core.Rule,
  case_id : String,
  outcome : @core.Decision,
  thresholds : @core.ThresholdEvidence,
  digest : String,
  runs : Array[@core.JevResponse],
) -> Assessment {
  let expected = outcome.label()
  let observations : Array[Observation] = []
  for i, response in runs {
    let answer = response.answers[rule.id]
    thresholds.add(case_id, i + 1, outcome, answer)
    let decision = @core.decide(rule, answer)
    observations.push({
      choice: answer.choice,
      probability: answer.probability_of(answer.choice),
      confidence: answer.confidence,
      decision: decision.label(),
      reason: if decision == @core.DecideReview {
        Some(review_reason(rule, answer))
      } else {
        None
      },
    })
  }
  let matched = observations.all(fn(o) { o.decision == expected })
  {
    expected,
    sha256: Some(digest),
    runs: observations,
    status: if matched {
      "matched"
    } else {
      "mismatch"
    },
    unstable: observations.any(fn(o) { o.decision != observations[0].decision }),
    detail: None,
  }
}

///|
/// Validate the full batch, even if only one of its questions has a label.
fn Plan::assess(
  self : Plan,
  entry : @core.ReplayCase,
  scope : Map[String, @core.Scope],
  answers : @core.Recordings,
  minimum : Int,
  scores : Map[String, RuleScore],
) -> Map[String, Assessment] raise {
  let results : Map[String, Assessment] = Map([])
  let digests : Map[Int, String] = Map([])
  for item in self.items {
    let id = item.rule.id
    guard item.route is Ready(index) else { continue }
    scores[id].selected += 1
    if entry.expect is Some(expected) && expected.get(id) == scope.get(id) {
      scores[id].scope_matched += 1
    }
    guard entry.outcomes.get(id) is Some(outcome) else { continue }
    let batch = self.batches[index]
    let digest = match digests.get(index) {
      Some(key) => key
      None => {
        let key = batch.digest()
        if answers.by_digest.get(key) is Some(rows) {
          rows[0].validate_batch(self.model, batch.ids) catch {
            err =>
              raise @core.GateError(
                "Recording '\{key}': \{@core.safe_message(err)}",
              )
          }
        }
        digests[index] = key
        key
      }
    }
    let runs = answers.by_digest.get(digest).unwrap_or([])
    if runs.length() >= minimum {
      results[id] = score_batch(
        item.rule,
        entry.id,
        outcome,
        scores[id].thresholds,
        digest,
        runs,
      )
    } else {
      // A scope mismatch already fails its assertion. Fix the scope before
      // asking for new answers for an unintended request.
      let changed = entry.expect.unwrap().get(id) != scope.get(id)
      let detail = if changed {
        "scope changed, no matching recording"
      } else {
        "\{runs.length()}/\{minimum} required runs for \{digest}"
      }
      results[id] = {
        expected: outcome.label(),
        sha256: Some(digest),
        runs: [],
        status: if changed {
          "scope_changed"
        } else {
          "missing_answers"
        },
        unstable: false,
        detail: Some(detail),
      }
    }
  }
  for id, outcome in entry.outcomes {
    if !results.contains(id) {
      results[id] = {
        expected: outcome.label(),
        sha256: None,
        runs: [],
        status: "no_request",
        unstable: false,
        detail: Some("no request for this rule"),
      }
    }
    if !scores.contains(id) {
      scores[id] = RuleScore::new()
    }
    scores[id].add(results[id])
  }
  results
}
