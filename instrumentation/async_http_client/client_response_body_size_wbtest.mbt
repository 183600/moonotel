// `http.response.body.size` must follow the response body framing. When both
// `Transfer-Encoding` and `Content-Length` are present, RFC 9112 requires the
// recipient to ignore `Content-Length`, so the decoded body size is the only
// value the transport can report.

///|
test "response_body_size_prefers_chunked_body_over_content_length" {
  for value in ["0", "1", "11", "100"] {
    let headers : @http.Headers = Map([
      (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
      (@http.CaseInsensitiveString("Content-Length"), value),
    ])
    assert_eq(response_body_size(headers, 5), Some(5))
  }
}

///|
test "response_body_size_uses_chunked_body_without_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  assert_eq(response_body_size(headers, 5), Some(5))
}

///|
test "response_body_size_uses_a_declared_length_without_transfer_encoding" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "5"),
  ])
  assert_eq(response_body_size(headers, 5), Some(5))
}

///|
test "response_body_size_falls_back_to_the_read_body_size" {
  let headers : @http.Headers = Map([])
  assert_eq(response_body_size(headers, 5), Some(5))
}

///|
test "response_body_size_ignores_malformed_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "1_0"),
  ])
  assert_eq(response_body_size(headers, 5), Some(5))
}

///|
test "response_body_size_omits_an_unknown_compressed_size" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
  ])
  assert_eq(response_body_size(headers, 5), None)
}

///|
test "response_body_size_keeps_a_declared_compressed_size" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
    (@http.CaseInsensitiveString("Content-Length"), "25"),
  ])
  assert_eq(response_body_size(headers, 25), Some(25))
}

///|
test "response_body_size_uses_chunked_body_for_encoded_response_without_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  assert_eq(response_body_size(headers, 5), Some(5))
}

///|
test "response_body_size_uses_the_compressed_body_size_for_transfer_encoding" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
    (@http.CaseInsensitiveString("Content-Length"), "25"),
  ])
  assert_eq(response_body_size(headers, 18), Some(18))
}

///|
test "response_body_size_treats_identity_encoding_as_unencoded" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), " identity "),
    (@http.CaseInsensitiveString("Content-Length"), "5"),
  ])
  assert_eq(response_body_size(headers, 5), Some(5))
}
