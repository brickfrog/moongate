///|
test "fit is exact over the boundaries of a small decision grid" {
  // All possible acceptance sets on this grid have a representative among
  // its valid upper endpoints. Enumerate them independently of the fitter.
  let observations : Array[(Decision, ChoiceAnswer)] = []
  let decisions : Array[Decision] = [
    DecideViolation,
    DecideCompliant,
    DecideReview,
  ]
  for expected in decisions {
    for
      answer in [
        answer_of(label_violation, 0.9, 0.6),
        answer_of(label_compliant, 0.8, 0.9),
        answer_of(label_compliant, 1.0, 1.0),
        answer_of(label_violation, 0.5, 0.9),
        answer_of(label_insufficient, 1.0, 1.0),
        answer_of(label_violation, 0.8, 0.0),
      ] {
      observations.push((expected, answer))
    }
  }
  let rules = []
  for min_probability in [0.8, 0.9, 1.0] {
    for min_confidence in [0.0, 0.6, 0.9, 1.0] {
      rules.push(sample_rule(Advisory, { min_probability, min_confidence, }))
    }
  }
  for a in observations {
    for b in observations {
      for c in observations {
        let fit = ThresholdEvidence::new()
        let rows = [a, b, c]
        for i, row in rows {
          fit.add("change", i + 1, row.0, row.1)
        }
        let valid = fn(rule : Rule) {
          rows.all(fn(row) { decide(rule, row.1) == row.0 })
        }
        match fit.strictest() {
          Some(limits) => {
            assert_true(valid(sample_rule(Advisory, limits)))
            for rule in rules {
              if valid(rule) {
                assert_true(
                  rule.thresholds.min_probability <= limits.min_probability,
                )
                assert_true(
                  rule.thresholds.min_confidence <= limits.min_confidence,
                )
              }
            }
          }
          None => {
            assert_false(rules.any(valid))
            assert_true(fit.conflict() is Some(_))
          }
        }
      }
    }
  }
}

///|
test "a necessary review can conflict with two otherwise satisfiable decisions" {
  let fit = ThresholdEvidence::new()
  assert_true(fit.strictest() is None && fit.to_json() is Null)
  fit.add("ambiguous", 2, DecideReview, answer_of(label_violation, 0.88, 0.81))
  fit.add("mistake", 1, DecideViolation, answer_of(label_violation, 0.88, 0.98))
  assert_true(fit.conflict() is None)
  fit.add("fix", 1, DecideCompliant, answer_of(label_compliant, 1.0, 0.81))
  assert_true(fit.strictest() is None)
  assert_true(fit.conflict().unwrap().contains("'ambiguous' run 2"))
}
