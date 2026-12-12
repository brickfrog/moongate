///|
/// The scope of one complete question, independent of file ordering.
pub(all) struct Scope {
  paths : Array[String]
  context : Array[String]
} derive(Eq, ToJson)

///|
pub(all) struct ReplayCase {
  id : String
  base : String
  head : String
  expect : Map[String, Scope]?
}

///|
/// Missing expectations are allowed for comparison only. An explicit empty
/// object asserts that no rule should send anything for this change.
pub fn parse_cases(
  text : String,
  comparison~ : Bool,
) -> Array[ReplayCase] raise {
  let root = expect_object(parse_strict(text, "cases file"), "cases file")
  reject_unknown(root, ["version", "cases"], "cases file")
  if expect_int(field(root, "version", "cases file"), "version") != 1 {
    raise GateError("Expected cases file version 1.")
  }
  let cases = expect_array(field(root, "cases", "cases file"), "cases")
  if cases.is_empty() {
    raise GateError("Provide at least one replay case.")
  }
  let out : Array[ReplayCase] = []
  let seen : Map[String, Unit] = Map([])
  for entry in cases {
    let obj = expect_object(entry, "replay case")
    reject_unknown(obj, ["id", "base", "head", "expect"], "replay case")
    let id = expect_string(field(obj, "id", "replay case"), "case id")
    let what = "Case '\{sanitize_line(id)}'"
    if id.trim(chars=" \t\r\n").is_empty() || id != sanitize_line(id) {
      raise GateError("Case ids must be nonempty single lines.")
    }
    if seen.contains(id) {
      raise GateError("Duplicate case id '\{id}'.")
    }
    seen[id] = ()
    let ref_name = fn(key : String) -> String raise {
      let name = expect_string(field(obj, key, what), key)
      if name.is_empty() || name.contains_char('\u{0}') {
        raise GateError("\{what} has an invalid \{key} ref.")
      }
      name
    }
    let expect = match obj.get("expect") {
      None =>
        if comparison {
          None
        } else {
          raise GateError(
            "\{what} needs 'expect' unless comparing with --against.",
          )
        }
      Some(value) => {
        let scopes : Map[String, Scope] = Map([])
        for rule, expected in expect_object(value, "\{what} expect") {
          validate_rule_id(rule)
          let ctx = "\{what} expectation for '\{rule}'"
          let scope = expect_object(expected, ctx)
          reject_unknown(scope, ["paths", "context"], ctx)
          let paths = scope_paths(field(scope, "paths", ctx), ctx)
          if paths.is_empty() {
            raise GateError("\{ctx} must have at least one changed path.")
          }
          let context = match scope.get("context") {
            None => []
            Some(paths) => scope_paths(paths, ctx)
          }
          scopes[rule] = { paths, context, }
        }
        Some(scopes)
      }
    }
    out.push({ id, base: ref_name("base"), head: ref_name("head"), expect, })
  }
  out
}

///|
fn scope_paths(value : Json, what : String) -> Array[String] raise {
  let paths = []
  for entry in expect_array(value, what) {
    let path = expect_string(entry, what)
    validate_rel_path(path, what)
    paths.push(path)
  }
  paths.sort()
  for i = 1; i < paths.length(); i = i + 1 {
    if paths[i - 1] == paths[i] {
      raise GateError(
        "\{what} has a duplicate path '\{sanitize_line(paths[i])}'.",
      )
    }
  }
  paths
}
