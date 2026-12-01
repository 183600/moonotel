// White-box tests: a `://` sequence only starts an authority after a valid
// URL scheme. Otherwise it belongs to a relative path or query.

///|
test "split_url_path_query_ignores_invalid_scheme_separators" {
  assert_eq(
    split_url_path_query("/foo://user:pass@host?x=1"),
    ("/foo://user:pass@host", "x=1"),
  )
  assert_eq(
    split_url_path_query("example.com?next=http://user:pass@host"),
    ("example.com", "next=http://user:pass@host"),
  )
  assert_eq(
    split_url_path_query("1http://example.com/x?q=1"),
    ("1http://example.com/x", "q=1"),
  )
}

///|
test "split_url_path_query_handles_valid_schemes" {
  assert_eq(
    split_url_path_query("https://example.com/a://b?q=1"),
    ("/a://b", "q=1"),
  )
  assert_eq(
    split_url_path_query("https://user:pass@example.com/x#frag"),
    ("/x", ""),
  )
}

///|
test "split_url_path_query_handles_absolute_uris_without_authority" {
  assert_eq(
    split_url_path_query("http:/items?q=1#frag"),
    ("/items", "q=1"),
  )
  assert_eq(split_url_path_query("https:/items#frag"), ("/items", ""))
  assert_eq(split_url_path_query("http:?q=1"), ("", "q=1"))
  assert_eq(split_url_path_query("http:"), ("", ""))
  // A schemeless host with an unparsable port is not an authority-less URI.
  assert_eq(
    split_url_path_query("example.com:not-a-port/x"),
    ("example.com:not-a-port/x", ""),
  )
}

///|
test "count_ipv6_side_groups_rejects_empty_groups" {
  assert_eq(count_ipv6_side_groups("", true), 0)
  assert_eq(count_ipv6_side_groups(":", true), -1)
  assert_eq(count_ipv6_side_groups("1::2", false), -1)
}

///|
test "authority_has_empty_port_requires_a_closing_bracket" {
  assert_true(authority_has_empty_port("example.com:"))
  assert_true(authority_has_empty_port("[::1]:"))
  assert_false(authority_has_empty_port("[::1"))
  assert_false(authority_has_empty_port("[::1]:80"))
  assert_false(authority_has_empty_port("example.com"))
}
