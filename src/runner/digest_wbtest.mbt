///|
test "request identities hash the original UTF-8 bytes" {
  for
    (body, expected) in [
      (
        "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      ),
      (
        "🚪Résumé\n", "2e97e0a0e0c152da58b73a745a7838d21b8e3b5b036346e76cd95ec6c7ddd321",
      ),
    ] {
    let batch : Batch = { ids: [], bytes: @utf8.encode(body).length(), body, }
    assert_eq(batch.digest(), expected)
  }
}
