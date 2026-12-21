// White-box coverage for the private JSON buffer helpers and the numeric
// normalization used by response decoding. The public decoder only passes
// already validated JSON numbers to these helpers, so these tests exercise the
// remaining malformed and boundary branches directly.

///|
fn private_json_buf_text(sb : JsonBuf) -> String {
  @utf8.decode_lossy(sb.to_bytes())
}

///|
test "json_write_int32 writes signed decimal values" {
  let cases : Array[(Int32, String)] = [
    (0, "0"),
    (1, "1"),
    (42, "42"),
    (-1, "-1"),
    (-42, "-42"),
    (2147483647, "2147483647"),
    (-2147483648, "-2147483648"),
  ]
  for pair in cases {
    let (value, expected) = pair
    let sb = JsonBuf::new(1)
    json_write_int32(sb, value)
    assert_eq(private_json_buf_text(sb), expected)
  }
}

///|
test "json_write_uint32 writes the unsigned bit pattern" {
  let cases : Array[(Int32, String)] = [
    (0, "0"),
    (1, "1"),
    (-1, "4294967295"),
    (-2147483648, "2147483648"),
    (2147483647, "2147483647"),
  ]
  for pair in cases {
    let (value, expected) = pair
    let sb = JsonBuf::new(1)
    json_write_uint32(sb, value)
    assert_eq(private_json_buf_text(sb), expected)
  }
}

///|
test "write_char appends non-ascii characters as utf8" {
  let sb = JsonBuf::new(1)
  sb.write_char('a')
  sb.write_char((0xE9).unsafe_to_char())
  sb.write_char((0x1F923).unsafe_to_char())
  sb.write_char('z')
  assert_eq(private_json_buf_text(sb), "aé🤣z")
}

///|
test "json_normalize_numeric_int64 accepts whole number forms" {
  let cases : Array[(String, String)] = [
    ("0", "0"),
    ("-0", "0"),
    ("0.0", "0"),
    ("00", "0"),
    ("1.0", "1"),
    ("1.00e1", "10"),
    ("12300e-2", "123"),
    ("1e2", "100"),
    ("1e+2", "100"),
    ("1E-0", "1"),
    ("0.001e5", "100"),
    ("0.001e6", "1000"),
    ("-1.20e1", "-12"),
    ("9223372036854775807.0", "9223372036854775807"),
    ("-9223372036854775808.0", "-9223372036854775808"),
    ("0e1000000", "0"),
    ("0.0e-1000000", "0"),
  ]
  for pair in cases {
    let (token, expected) = pair
    assert_eq(json_normalize_numeric_int64(token), Some(expected))
  }
}

///|
test "json_normalize_numeric_int64 rejects malformed numbers" {
  for
    token in [
      "", "-", ".5", "-.5", ".", "1.", "e1", "1e", "1e+", "1e-", "1e+x", "1e-x",
      "1x", "1e2x", "1_0", "1..0", "1e1.0", "1.5", "10e-2", "1e-2", "1e999999999",
      "1e-999999999",
    ] {
    assert_eq(json_normalize_numeric_int64(token), None)
  }
}

///|
test "json_parse_decimal_int64 accepts boundary values and rejects malformed tokens" {
  let cases : Array[(String, Int64)] = [
    ("0", 0L),
    ("-0", 0L),
    ("42", 42L),
    ("-42", -42L),
    ("9223372036854775807", 9223372036854775807L),
    ("-9223372036854775808", -9223372036854775808L),
  ]
  for pair in cases {
    let (token, expected) = pair
    assert_eq(json_parse_decimal_int64(token), Some(expected))
  }
  for
    token in [
      "", "-", "+1", "1x", "--1", " 1", "9223372036854775808", "-9223372036854775809",
      "18446744073709551616",
    ] {
    assert_eq(json_parse_decimal_int64(token), None)
  }
}

///|
test "json_parse_partial_success enforces the nesting depth boundary" {
  match json_parse_partial_success("{}", 0, JSON_MAX_NESTING_DEPTH) {
    None => ()
    Some(_) => fail("depth at the limit must be rejected")
  }
  match json_parse_partial_success("{}", 0, JSON_MAX_NESTING_DEPTH - 1) {
    Some((rejected, message, after)) => {
      assert_eq(rejected, 0L)
      assert_eq(message, "")
      assert_eq(after, 2)
    }
    None => fail("an empty partialSuccess below the limit must be accepted")
  }
}
