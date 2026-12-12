///|
/// Keep case names, policy changes and paths out of the trusted Markdown
/// structure. Only rule IDs (restricted to [a-z0-9_]) enter table cells.
fn code_block(text : String) -> String {
  "    " + text.replace_all(old="\n", new="\n    ") + "\n\n"
}

///|
fn markdown_status(exit_code : Int, asserted : Int) -> String {
  match exit_code {
    0 => if asserted == 0 { "Policy comparison" } else { "Policy tests passed" }
    1 => "Policy tests failed"
    _ => "Policy tests incomplete"
  }
}

///|
fn ratio(n : Int, total : Int) -> String {
  if total == 0 {
    "—"
  } else {
    "\{n}/\{total}"
  }
}

///|
fn score_rows(
  out : StringBuilder,
  name : String,
  scores : Map[String, RuleScore],
) -> Unit {
  for id, s in scores {
    let caught = ratio(s.caught, s.violations)
    let interrupted = ratio(s.interrupted, s.clean)
    let referred = ratio(s.sent_to_review, s.review)
    let exact = ratio(s.scope_matched, s.selected)
    let unstable = ratio(s.unstable, s.repeated)
    out.write_string(
      "| \{name} | \{id} | \{exact} | \{caught} | \{interrupted} | \{referred} | \{unstable} | \{s.unscored} |\n",
    )
  }
}

///|
fn ReplaySummary::markdown(
  self : ReplaySummary,
  exit_code : Int,
  total : Int,
  comparing : Bool,
  highlights : Array[String],
  log : String,
) -> String {
  let { asserted, mismatches, changed, scores, previous_scores, .. } = self
  let out = StringBuilder()
  out.write_string("### \{markdown_status(exit_code, asserted)}\n\n")
  out.write_string(
    "**\{asserted}/\{total} cases asserted** · \{mismatches} mismatched · No API calls\n\n",
  )
  if comparing {
    let delta = self.comparison
    out.write_string(
      "Cases with changed requests: \{changed}. Outcome tests: \{delta.compared} compared, **\{delta.improved} improved**, **\{delta.regressed} regressed**, \{delta.unscored} unpaired.\n\n",
    )
    if self.run_comparison.compared > 0 {
      out.write_string(self.run_comparison.describe() + "\n\n")
    }
  }
  if !scores.is_empty() || !previous_scores.is_empty() {
    out.write_string(
      "| Policy | Rule | Scope matched | Caught | Clean interrupted | Referred | Unstable | Unscored |\n",
    )
    out.write_string(
      "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |\n",
    )
    score_rows(out, "Previous", previous_scores)
    score_rows(out, "Current", scores)
    out.write_string(
      "\nA dash means no examples. Each change counts once per rule. Only repeated cases can show instability.\n\n",
    )
  }
  for id, s in scores {
    if s.selected == 0 {
      out.write_string("- \{id} has no matching change.\n")
    } else if s.scored == 0 {
      out.write_string("- \{id} has no scored decisions.\n")
    } else {
      if s.violations == 0 {
        out.write_string(
          "- \{id} has no scored violation. Detection is untested.\n",
        )
      }
      if s.clean == 0 {
        out.write_string(
          "- \{id} has no scored clean change. False alarms are untested.\n",
        )
      }
    }
  }
  if !highlights.is_empty() {
    out.write_string("\n**Review these changes**\n\n")
    out.write_string(code_block(highlights.join("\n")))
  }
  out.write_string("\n<details>\n<summary>Full replay report</summary>\n\n")
  out.write_string(code_block(log))
  out.write_string("</details>\n")
  out.to_string()
}
