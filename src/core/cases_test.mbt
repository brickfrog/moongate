///|
test "a missing scope is different from explicitly expecting no requests" {
  let no_scope =
    #|{"version":1,"cases":[{"id":"a","base":"b","head":"h"}]}
  assert_true(parse_cases(no_scope, comparison=true)[0].expect is None)
  let empty =
    #|{"version":1,"cases":[{"id":"a","base":"b","head":"h","expect":{}}]}
  assert_true(
    parse_cases(empty, comparison=false)[0].expect.unwrap().is_empty(),
  )
  let selected =
    #|{"version":1,"cases":[{"id":"a","base":"b","head":"h","expect":{"r":{"paths":["b","a"]}}}]}
  let scope = parse_cases(selected, comparison=false)[0].expect.unwrap()["r"]
  assert_true(scope.paths == ["a", "b"] && scope.context.is_empty())
}

///|
test "bad expectations, duplicate labels and unsafe input are errors" {
  let item =
    #|{"id":"a","base":"b","head":"h","expect":{}}
  let inputs = [
    "",
    item + "," + item,
    item.replace_all(old="expect", new="expects"),
    item.replace_all(old="{}", new="null"),
    item.replace_all(old="{}", new="{\"r\":{\"paths\":[]}}"),
    item.replace_all(old="{}", new="{\"r\":{\"paths\":[\"a\",\"a\"]}}"),
    item.replace_all(old="{}", new="{\"r\":{\"paths\":[\"../a\"]}}"),
    item.replace_all(
      old="{}",
      new="{\"r\":{\"paths\":[\"a\"],\"contexts\":[]}}",
    ),
    item.replace_all(old="\"a\"", new="\"a\\n::error::\""),
    item.replace_all(old="\"b\"", new="\"\\u0000\""),
    item.replace_all(old=",\"expect\":{}", new=""),
    item.replace_all(old="\"head\"", new="\"base\""),
  ]
  for input in inputs {
    try
      parse_cases("{\"version\":1,\"cases\":[\{input}]}", comparison=false)
    catch {
      _ => ()
    } noraise {
      _ => fail("Accepted invalid case '\{input}'")
    }
  }
}
