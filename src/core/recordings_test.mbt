///|
test "expected decisions are optional, explicit and separate from Jev labels" {
  let fixture =
    #|{"version":1,"advisory_only":true,"runs":3,"cases":[
    #|  {"id":"bug","base":"a","head":"b","expect":{
    #|    "one":{"paths":["x"],"outcome":"violation"},
    #|    "two":{"paths":["x"],"outcome":"review"},
    #|    "three":{"paths":["x"],"outcome":"compliant"},
    #|    "four":{"paths":["x"]}}}]}
  let suite = parse_suite(fixture, comparison=false)
  assert_true(suite.runs == 3 && suite.advisory_only && suite.has_outcomes())
  let expected = suite.cases[0].outcomes
  assert_true(expected["one"] == DecideViolation)
  assert_true(expected["two"] == DecideReview)
  assert_true(expected["three"] == DecideCompliant)
  assert_true(!expected.contains("four"))
  for
    (old, new) in [
      ("true", "\"true\""),
      ("3,", "0,"),
      ("3,", "1.2,"),
      ("3,", "-1,"),
      ("3,", "2147483648,"),
      ("review", "insufficient_evidence"),
      ("compliant", "pass"),
      ("\"review\"", "null"),
      ("runs", "repeat"),
      ("\"runs\":3", "\"require_coverage\":[\"scope\",\"scope\"]"),
      ("\"runs\":3", "\"require_coverage\":[\"insufficient_evidence\"]"),
      ("\"runs\":3", "\"require_coverage\":false"),
      ("\"runs\":3", "\"$schema\":true"),
    ] {
    try parse_suite(fixture.replace_all(old~, new~), comparison=false) catch {
      _ => ()
    } noraise {
      _ => fail("Accepted invalid case option \{new}")
    }
  }
}

///|
let test_digest = "7b3cdec3c215b217cdc5363bf29a90ad19daa9dc02b29da1d82bc4d848d97fde"

///|
fn test_response() -> JevResponse {
  {
    model: default_model,
    input_tokens: Some(14),
    answers: {
      "one": answer_of(label_violation, 0.97, 0.94),
      "two": answer_of(label_insufficient, 0.72, 0.31),
    },
  }
}

///|
test "recordings retain every observation and only decision data" {
  let live =
    #|{"model":"jev-1.13.0","trace":"not persisted","usage":{"input_tokens":15,"other":6},
    #|"answers":{"one":{"type":"choice","choice":"compliant","confidence":0.81,
    #|"probabilities":{"violation":0.1,"compliant":0.9,"insufficient_evidence":0.0},
    #|"explanation":"not persisted"}}}
  let response = decode_response(live, ["one"])
  let recordings : Recordings = {
    by_digest: Map([(test_digest, [response, response])]),
  }
  let text = recordings.render()
  assert_false(text.contains("persisted") || text.contains("other"))
  let saved = parse_recordings(text)
  let runs = saved.by_digest[test_digest]
  assert_true(runs.length() == 2 && runs[0].input_tokens == Some(15))
  assert_true(runs[1].answers["one"] == response.answers["one"])
  assert_true(saved.render() == text)
  test_response().validate_batch(default_model, ["two", "one"])
}

///|
test "recordings reject malformed or mixed batches before use" {
  let model = default_model
  let row = test_response()
  let data : Recordings = { by_digest: Map([(test_digest, [row])]), }
  let text = data.render()
  let invalid = [
    text.replace_all(old="\"version\": 1", new="\"version\": 2"),
    text.replace_all(old=test_digest, new="abcdef"),
    text.replace_all(old=test_digest, new=test_digest.to_upper()),
    text.replace_all(old=model, new="jev-latest"),
    text.replace_all(old=model, new="jev-preview"),
    text.replace_all(old="\"input_tokens\":14", new="\"input_tokens\":-1"),
    text.replace_all(old="\"model\"", new="\"unknown\""),
    text.replace_all(old="\"type\":", new="\"extra\":true,\"type\":"),
    text.replace_all(old="0.97", new="0.05"),
    text.replace_all(old="0.94", new="2"),
    text.replace_all(old="\"two\":", new="\"one\":"),
    text.replace_all(old="\"two\":", new="\"Two\":"),
    text.replace_all(
      old="\"choice\":\"violation\"",
      new="\"choice\":\"compliant\"",
    ),
    "{\"version\":1,\"recordings\":{\"\{test_digest}\":[]}}",
  ]
  for value in invalid {
    try parse_recordings(value) catch {
      _ => ()
    } noraise {
      _ => fail("Accepted invalid recordings \{value}")
    }
  }
  for
    other in [
      { ..row, model: "jev-1.14.0", },
      { ..row, answers: { "one": row.answers["one"] }, },
      {
        ..row,
        answers: { "one": row.answers["one"], "other": row.answers["two"] },
      },
    ] {
    data.by_digest[test_digest].push(other)
    try parse_recordings(data.render()) catch {
      _ => ()
    } noraise {
      _ => fail("Accepted repetitions with different models or IDs")
    }
    data.by_digest[test_digest].pop() |> ignore
  }
}
