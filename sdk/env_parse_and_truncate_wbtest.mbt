///|
test "parse_decimal_int_rejects_empty_input" {
  assert_eq(parse_decimal_int(""[:]), None)
}

///|
test "parse_decimal_double_accepts_decimal_forms" {
  let cases : Array[(String, Double)] = [
    ("0", 0.0),
    ("-0", -0.0),
    ("0.5", 0.5),
    (".5", 0.5),
    ("5.", 5.0),
    ("+1.5", 1.5),
    ("1e3", 1000.0),
    ("1E-3", 0.001),
    ("1.25e+2", 125.0),
  ]
  for pair in cases {
    let (token, expected) = pair
    assert_eq(parse_decimal_double(token[:]), Some(expected))
  }
}

///|
test "parse_decimal_double_rejects_non_decimal_forms" {
  for
    token in [
      "", "-", "+", ".", "e1", "1e", "1e+", "1e-", "1_0", "0x1p-1", "0X1P-1", "inf",
      "Infinity", "nan", "NaN", "1x", "1.2.3", "1e2.0",
    ] {
    assert_eq(parse_decimal_double(token[:]), None)
  }
}

///|
test "truncate_string_keeps_value_for_a_negative_limit" {
  assert_eq(truncate_string("abcdef", -1), "abcdef")
  assert_eq(truncate_string("", -1), "")
}
