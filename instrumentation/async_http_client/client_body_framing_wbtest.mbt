// Header capture must describe the body-framing header the async HTTP client
// actually writes: an empty request body has no framing field (the header
// block is terminated by a bare CRLF), a non-empty body without a usable
// `Content-Length` is sent with chunked framing, and a caller-supplied
// `Content-Length` selects fixed-length framing while `Transfer-Encoding` is
// dropped.

///|
test "wire_request_headers_reports_no_framing_for_an_empty_body" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("X-Test"), "1"),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  let wire = wire_request_headers(headers, 0)
  assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), None)
  assert_eq(wire.get(@http.CaseInsensitiveString("transfer-encoding")), None)
  assert_eq(wire.get(@http.CaseInsensitiveString("x-test")), Some("1"))
}

///|
test "wire_request_headers_reports_chunked_body_framing" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Transfer-Encoding"), "gzip"),
  ])
  let wire = wire_request_headers(headers, 3)
  assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), None)
  assert_eq(
    wire.get(@http.CaseInsensitiveString("transfer-encoding")),
    Some("chunked"),
  )
}

///|
test "wire_request_headers_preserves_a_caller_supplied_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "3"),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "gzip"),
  ])
  let wire = wire_request_headers(headers, 3)
  assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), Some("3"))
  assert_eq(wire.get(@http.CaseInsensitiveString("transfer-encoding")), None)
}

///|
test "wire_request_headers_ignores_an_unusable_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "not-a-number"),
  ])
  let wire = wire_request_headers(headers, 3)
  assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), None)
  assert_eq(
    wire.get(@http.CaseInsensitiveString("transfer-encoding")),
    Some("chunked"),
  )
}

///|
test "wire_request_headers_rejects_content_length_values_without_digits_only" {
  for value in ["+5", "-0", "1_0", "0x5", ""] {
    let headers : @http.Headers = Map([
      (@http.CaseInsensitiveString("Content-Length"), value),
    ])
    let wire = wire_request_headers(headers, 3)
    assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), None)
    assert_eq(
      wire.get(@http.CaseInsensitiveString("transfer-encoding")),
      Some("chunked"),
    )
  }
}

///|
test "wire_request_headers_ignores_a_content_length_that_overflows_int64" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "99999999999999999999"),
  ])
  let wire = wire_request_headers(headers, 3)
  assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), None)
  assert_eq(
    wire.get(@http.CaseInsensitiveString("transfer-encoding")),
    Some("chunked"),
  )
}

///|
test "wire_request_headers_accepts_and_normalizes_digit_content_length" {
  for pair in [("5", "5"), (" 5 ", "5"), ("05", "05"), ("0", "0")] {
    let (value, expected) = pair
    let headers : @http.Headers = Map([
      (@http.CaseInsensitiveString("Content-Length"), value),
    ])
    let wire = wire_request_headers(headers, 3)
    assert_eq(
      wire.get(@http.CaseInsensitiveString("content-length")),
      Some(expected),
    )
    assert_eq(wire.get(@http.CaseInsensitiveString("transfer-encoding")), None)
  }
}

///|
test "is_valid_http_header_name_rejects_empty_names" {
  assert_false(is_valid_http_header_name(""))
  assert_false(is_valid_http_header_name("bad name"))
  assert_false(is_valid_http_header_name("bad\tname"))
  assert_true(is_valid_http_header_name("x-test"))
}

///|
test "wire_request_headers_rejects_content_length_with_embedded_crlf" {
  for value in ["5\r\n6", "5\n6", "5\r6"] {
    let headers : @http.Headers = Map([
      (@http.CaseInsensitiveString("Content-Length"), value),
    ])
    let wire = wire_request_headers(headers, 3)
    assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), None)
    assert_eq(
      wire.get(@http.CaseInsensitiveString("transfer-encoding")),
      Some("chunked"),
    )
  }
}

///|
test "wire_request_headers_sanitizes_usable_content_length_edges" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "5\r\n"),
  ])
  let wire = wire_request_headers(headers, 5)
  assert_eq(wire.get(@http.CaseInsensitiveString("content-length")), Some("5"))
  assert_eq(wire.get(@http.CaseInsensitiveString("transfer-encoding")), None)
}
