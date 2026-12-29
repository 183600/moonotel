// `http.response.body.size` must follow the response body framing. When both
// `Transfer-Encoding` and `Content-Length` are present, RFC 9112 requires the
// recipient to ignore `Content-Length`. If the transport decompressed the
// body, the bytes read are decoded and the compressed wire size is unknown.

///|
test "response_body_size_prefers_chunked_body_over_content_length" {
  for value in ["0", "1", "11", "100"] {
    let headers : @http.Headers = Map([
      (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
      (@http.CaseInsensitiveString("Content-Length"), value),
    ])
    assert_eq(response_body_size(headers, 5, false), Some(5))
  }
}

///|
test "response_body_size_uses_chunked_body_without_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  assert_eq(response_body_size(headers, 5, false), Some(5))
}

///|
test "response_body_size_uses_a_declared_length_without_transfer_encoding" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "5"),
  ])
  assert_eq(response_body_size(headers, 5, false), Some(5))
}

///|
test "response_body_size_falls_back_to_the_read_body_size" {
  let headers : @http.Headers = Map([])
  assert_eq(response_body_size(headers, 5, false), Some(5))
}

///|
test "response_body_size_ignores_malformed_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "1_0"),
  ])
  assert_eq(response_body_size(headers, 5, false), Some(5))
}

///|
test "response_body_size_omits_an_unknown_compressed_size" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
  ])
  assert_eq(response_body_size(headers, 5, true), None)
}

///|
test "response_body_size_keeps_a_declared_compressed_size" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
    (@http.CaseInsensitiveString("Content-Length"), "25"),
  ])
  assert_eq(response_body_size(headers, 25, false), Some(25))
}

///|
test "response_body_size_omits_a_decompressed_chunked_body_size" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  assert_eq(response_body_size(headers, 5, true), None)
}

///|
test "response_body_size_uses_the_read_size_for_manual_compression" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  assert_eq(response_body_size(headers, 18, false), Some(18))
}

///|
test "response_body_size_uses_a_close_delimited_body_for_manual_compression" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
  ])
  assert_eq(response_body_size(headers, 18, false), Some(18))
}

///|
test "response_body_size_ignores_content_length_with_manual_compression" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "gzip"),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
    (@http.CaseInsensitiveString("Content-Length"), "25"),
  ])
  assert_eq(response_body_size(headers, 18, false), Some(18))
}

///|
test "response_body_size_keeps_chunked_body_size_with_automatic_decompression" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  assert_eq(response_body_size(headers, 5, true), Some(5))
}

///|
test "response_body_size_treats_identity_encoding_as_unencoded" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), " identity "),
    (@http.CaseInsensitiveString("Content-Length"), "5"),
  ])
  assert_eq(response_body_size(headers, 5, false), Some(5))
}

///|
test "response_body_size_treats_an_empty_encoding_as_unencoded" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), ""),
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
  ])
  assert_eq(response_body_size(headers, 5, true), Some(5))
}

///|
test "response_body_size_treats_a_blank_encoding_as_unencoded" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Encoding"), "   "),
  ])
  assert_eq(response_body_size(headers, 18, true), Some(18))
}

///|
test "response_body_size_for_request_uses_head_content_length" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "42"),
  ])
  assert_eq(
    response_body_size_for_request(@http.RequestMethod::Head, headers, 0, true),
    Some(42),
  )
  let chunked : @http.Headers = Map([
    (@http.CaseInsensitiveString("Transfer-Encoding"), "chunked"),
    (@http.CaseInsensitiveString("Content-Length"), "42"),
  ])
  assert_eq(
    response_body_size_for_request(@http.RequestMethod::Head, chunked, 0, true),
    Some(42),
  )
}

///|
test "response_body_size_for_request_omits_head_zero_missing_or_malformed" {
  let missing : @http.Headers = Map([])
  assert_eq(
    response_body_size_for_request(@http.RequestMethod::Head, missing, 0, true),
    None,
  )
  for value in ["0", "-1", "+5", "1_0", "abc", "2147483648", ""] {
    let headers : @http.Headers = Map([
      (@http.CaseInsensitiveString("Content-Length"), value),
    ])
    assert_eq(
      response_body_size_for_request(
        @http.RequestMethod::Head,
        headers,
        0,
        true,
      ),
      None,
    )
  }
}

///|
test "response_body_size_for_request_keeps_non_head_zero_body_omitted" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "42"),
  ])
  assert_eq(
    response_body_size_for_request(@http.RequestMethod::Get, headers, 0, true),
    None,
  )
  assert_eq(
    response_body_size_for_request(@http.RequestMethod::Get, headers, 5, false),
    Some(42),
  )
}

///|
test "response_body_size_for_request_omits_no_body_statuses" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "42"),
  ])
  for status_code in [100, 101, 199, 204, 304] {
    // The transport discards the payload for these statuses, so even a
    // compliant Content-Length that describes the selected representation is
    // not the size of a response body.
    assert_eq(
      response_body_size_for_request(
        @http.RequestMethod::Get,
        headers,
        5,
        true,
        status_code~,
      ),
      None,
    )
  }
  for status_code in [200, 201, 299] {
    assert_eq(
      response_body_size_for_request(
        @http.RequestMethod::Connect,
        headers,
        5,
        false,
        status_code~,
      ),
      None,
    )
  }
  // An unsuccessful CONNECT response is an ordinary response that can carry a
  // body, so the header still describes its size.
  assert_eq(
    response_body_size_for_request(
      @http.RequestMethod::Connect,
      headers,
      5,
      false,
      status_code=300,
    ),
    Some(42),
  )
  // HEAD continues to use Content-Length as the representation size, except
  // where the response status forbids the header outright.
  assert_eq(
    response_body_size_for_request(
      @http.RequestMethod::Head,
      headers,
      0,
      true,
      status_code=200,
    ),
    Some(42),
  )
  assert_eq(
    response_body_size_for_request(
      @http.RequestMethod::Head,
      headers,
      0,
      true,
      status_code=304,
    ),
    Some(42),
  )
  for status_code in [100, 204] {
    assert_eq(
      response_body_size_for_request(
        @http.RequestMethod::Head,
        headers,
        0,
        true,
        status_code~,
      ),
      None,
    )
  }
}

///|
test "response_body_size_for_request_keeps_no_body_guard_for_204_and_304" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Length"), "5"),
  ])
  for status_code in [204, 304] {
    assert_eq(
      response_body_size_for_request(
        @http.RequestMethod::Get,
        headers,
        0,
        true,
        status_code~,
      ),
      None,
    )
  }
}
