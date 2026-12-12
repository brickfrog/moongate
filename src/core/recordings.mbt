///|
/// One sequence per exact request. Repeats stay together, including dissenting
/// answers. A suite's run count is a minimum and never discards older runs.
pub(all) struct Recordings {
  by_digest : Map[String, Array[JevResponse]]
}

///|
pub fn require_pinned(model : String) -> Unit raise {
  if model == "jev-latest" ||
    model == "jev-preview" ||
    model.trim(chars=" \t\r\n").is_empty() ||
    model != sanitize_line(model) {
    raise GateError(
      "Outcome tests need a pinned model, such as '\{default_model}'.",
    )
  }
}

///|
pub fn JevResponse::validate_batch(
  self : JevResponse,
  model : String,
  ids : Array[String],
) -> Unit raise {
  if self.model != model {
    raise GateError(
      "Recorded model does not match the requested model '\{sanitize_line(model)}'.",
    )
  }
  if self.answers.length() != ids.length() ||
    !ids.all(fn(id) { self.answers.contains(id) }) {
    raise GateError(
      "Recorded answers must cover exactly these rules: \{ids.join(", ")}.",
    )
  }
}

///|
/// Only store decision inputs, model and optional usage. Never round-trip a
/// vendor response or an unvalidated object from a file.
fn JevResponse::recording(self : JevResponse) -> Json {
  let answers : Map[String, Json] = Map([])
  for id, answer in self.answers {
    answers[id] = answer.to_json_value()
  }
  let row : Map[String, Json] = { "model": self.model.to_json() }
  if self.input_tokens is Some(n) {
    row["input_tokens"] = n.to_json()
  }
  row["answers"] = Json::object(answers)
  Json::object(row)
}

///|
/// A single line per response keeps diffs readable when topping up repeats.
pub fn Recordings::render(self : Recordings) -> String {
  let keys = self.by_digest.keys().to_array()
  keys.sort()
  let out = StringBuilder()
  out.write_string("{\n  \"version\": 1,\n  \"recordings\": {")
  for i, digest in keys {
    if i > 0 {
      out.write_string(",")
    }
    out.write_string("\n    \{digest.to_json().stringify()}: [")
    for j, response in self.by_digest[digest] {
      if j > 0 {
        out.write_string(",")
      }
      out.write_string("\n      \{response.recording().stringify()}")
    }
    out.write_string("\n    ]")
  }
  out.write_string("\n  }\n}\n")
  out.to_string()
}

///|
fn parse_recording(value : Json) -> JevResponse raise {
  let what = "recorded response"
  let obj = expect_object(value, what)
  reject_unknown(obj, ["model", "input_tokens", "answers"], what)
  let model = expect_string(field(obj, "model", what), "recorded model")
  require_pinned(model)
  let input_tokens = match obj.get("input_tokens") {
    Some(value) => {
      let n = expect_int(value, "input_tokens")
      if n < 0 {
        raise GateError("Recorded input_tokens must be nonnegative.")
      }
      Some(n)
    }
    None => None
  }
  let answers : Map[String, ChoiceAnswer] = Map([])
  for
    id, entry in expect_object(field(obj, "answers", what), "recorded answers") {
    validate_rule_id(id)
    let ctx = "recorded answer '\{id}'"
    reject_unknown(
      expect_object(entry, ctx),
      ["type", "choice", "probabilities", "confidence"],
      ctx,
    )
    answers[id] = decode_choice_answer(entry, id)
  }
  if answers.is_empty() {
    raise GateError("A recorded response must contain answers.")
  }
  { model, input_tokens, answers, }
}

///|
pub fn parse_recordings(text : String) -> Recordings raise {
  let what = "answers file"
  let obj = expect_object(parse_strict(text, what), what)
  reject_unknown(obj, ["version", "recordings"], what)
  if expect_int(field(obj, "version", what), "version") != 1 {
    raise GateError("Expected answers file version 1.")
  }
  let by_digest : Map[String, Array[JevResponse]] = Map([])
  for
    digest, value in expect_object(field(obj, "recordings", what), "recordings") {
    if digest.length() != 64 ||
      !digest
      .iter()
      .all(fn(c) { (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') }) {
      raise GateError(
        "Recording keys must be lowercase SHA-256 request digests.",
      )
    }
    let rows = expect_array(value, "recorded responses")
    if rows.is_empty() {
      raise GateError("Recording '\{digest}' has no responses.")
    }
    let runs : Array[JevResponse] = []
    let mut ids = []
    for i, row in rows {
      try {
        let response = parse_recording(row)
        if i == 0 {
          ids = response.answers.keys().to_array()
        } else {
          response.validate_batch(runs[0].model, ids)
        }
        runs.push(response)
      } catch {
        err =>
          raise GateError(
            "Recording '\{digest}' run \{i + 1}: \{safe_message(err)}",
          )
      }
    }
    by_digest[digest] = runs
  }
  { by_digest, }
}
