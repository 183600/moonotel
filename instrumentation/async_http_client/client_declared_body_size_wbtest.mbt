// The response `Content-Length` used for `http.response.body.size` must obey
// the HTTP field grammar instead of the transport's more permissive integer
// parser.

///|
test "declared_response_body_size_accepts_digit_content_length" {
  assert_eq(declared_response_body_size("0"), Some(0))
  assert_eq(declared_response_body_size("00"), Some(0))
  assert_eq(declared_response_body_size(" 42 "), Some(42))
  assert_eq(declared_response_body_size("2147483647"), Some(2147483647))
}

///|
test "declared_response_body_size_rejects_malformed_content_length" {
  for
    value in [
      "", "  ", "+5", "-0", "-5", "1_0", "0x5", "5 5", "2147483648",
      "9223372036854775808",
    ] {
    assert_eq(declared_response_body_size(value), None)
  }
}
