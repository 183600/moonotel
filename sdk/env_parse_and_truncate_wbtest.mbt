///|
test "parse_decimal_int_rejects_empty_input" {
  assert_eq(parse_decimal_int(""[:]), None)
}

///|
test "truncate_string_keeps_value_for_a_negative_limit" {
  assert_eq(truncate_string("abcdef", -1), "abcdef")
  assert_eq(truncate_string("", -1), "")
}
