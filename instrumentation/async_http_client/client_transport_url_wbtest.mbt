// White-box tests for the URL forms that the async HTTP transport cannot
// accept directly even though they are valid RFC 3986 references.

///|
test "parse_port_rejects_empty_and_overflowing_values" {
  assert_eq(parse_port(""[:]), -1)
  assert_eq(parse_port("8080"[:]), 8080)
  assert_eq(parse_port("65535"[:]), 65535)
  assert_eq(parse_port("65536"[:]), -1)
  assert_eq(parse_port("4294967296"[:]), -1)
  assert_eq(parse_port("999999999999999999999"[:]), -1)
}

///|
test "normalize_url_for_transport_lowercases_http_schemes" {
  assert_eq(
    normalize_url_for_transport("HTTP://example.com:/x"),
    "http://example.com/x",
  )
  assert_eq(
    normalize_url_for_transport("HtTpS://example.com:/x?q=1#frag"),
    "https://example.com/x?q=1#frag",
  )
}

///|
test "normalize_url_for_transport_removes_an_empty_port" {
  assert_eq(
    normalize_url_for_transport("http://example.com:"),
    "http://example.com",
  )
  assert_eq(
    normalize_url_for_transport("http://example.com:/x"),
    "http://example.com/x",
  )
  assert_eq(
    normalize_url_for_transport("http://example.com:?q=1"),
    "http://example.com?q=1",
  )
  assert_eq(
    normalize_url_for_transport("http://example.com:#frag"),
    "http://example.com#frag",
  )
  assert_eq(normalize_url_for_transport("http://[::1]:/x"), "http://[::1]/x")
  assert_eq(
    normalize_url_for_transport("http://user:pass@example.com:/x"),
    "http://user:pass@example.com/x",
  )
}

///|
test "normalize_url_for_transport_leaves_non_empty_and_malformed_ports" {
  for
    url in [
      "http://example.com:80/x", "http://example.com:8080/x", "http://example.com:80:/x",
      "http://example.com::/x", "http://[::1]:8080/x", "http://[::1]:80:/x",
    ] {
    assert_eq(normalize_url_for_transport(url), url)
  }
}

///|
test "normalize_url_for_transport_leaves_other_schemes_and_relative_urls" {
  for
    url in [
      "FTP://example.com:/x", "ftp://example.com:/x", "http+unix://sock:/x", "//example.com:/x",
      "/foo://example.com:/x", "example.com:/x",
    ] {
    assert_eq(normalize_url_for_transport(url), url)
  }
}

///|
test "split_url_for_transport_uses_a_normalized_empty_port" {
  assert_eq(
    split_url_for_transport("http://example.com:/x?q=1"),
    ("http://example.com", "/x?q=1"),
  )
  assert_eq(split_url_for_transport("https://[::1]:/"), ("https://[::1]", "/"))
}

///|
test "split_url_for_transport_strips_userinfo" {
  assert_eq(
    split_url_for_transport("http://user:pass@example.com/x?q=1"),
    ("http://example.com", "/x?q=1"),
  )
  assert_eq(
    split_url_for_transport("HTTP://user:pass@example.com:/x"),
    ("http://example.com", "/x"),
  )
}

///|
test "split_url_for_transport_drops_the_fragment_and_defaults_the_path" {
  // An absolute URL without a path is sent to the root path. A fragment is
  // never part of the request target, and a query without a path keeps the
  // root path in front of it.
  assert_eq(
    split_url_for_transport("http://example.com"),
    ("http://example.com", "/"),
  )
  assert_eq(
    split_url_for_transport("http://example.com#frag"),
    ("http://example.com", "/"),
  )
  assert_eq(
    split_url_for_transport("http://example.com/path#frag"),
    ("http://example.com", "/path"),
  )
  assert_eq(
    split_url_for_transport("http://example.com?q=1"),
    ("http://example.com", "/?q=1"),
  )
  assert_eq(
    split_url_for_transport("http://example.com?q=1#frag"),
    ("http://example.com", "/?q=1"),
  )
}

///|
test "transport_host_from_origin_supports_https_authorities" {
  assert_eq(
    transport_host_from_origin("https://example.com:8443"),
    Some("example.com:8443"),
  )
  assert_eq(
    transport_host_from_origin("https://[2001:db8::1]:4318"),
    Some("[2001:db8::1]:4318"),
  )
  assert_eq(
    transport_host_from_origin("http://example.com"),
    Some("example.com"),
  )
  assert_eq(transport_host_from_origin("https://"), None)
  assert_eq(transport_host_from_origin("HTTPS://example.com"), None)
  assert_eq(transport_host_from_origin("ftp://example.com"), None)
}

///|
test "wire_request_headers_uses_an_https_transport_host" {
  let headers : @http.Headers = Map([
    (@http.CaseInsensitiveString("Host"), "caller.example"),
  ])
  let wire = wire_request_headers(headers, 0, transport_host="example.com:8443")
  assert_eq(
    wire.get(@http.CaseInsensitiveString("host")),
    Some("example.com:8443"),
  )
  assert_eq(
    wire.get(@http.CaseInsensitiveString("user-agent")),
    Some("moonbit-http-client/1.1"),
  )
}
