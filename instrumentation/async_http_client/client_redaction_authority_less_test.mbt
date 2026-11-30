// Regression tests: an authority-less absolute URI has no userinfo component,
// so a `://` sequence later in its path, query or fragment must not be treated
// as the start of an authority.

///|
test "redact_url_keeps_authority_less_uri_path_unchanged" {
  assert_eq(
    @async_http_client.redact_url("http:/path://user:pass@host"),
    "http:/path://user:pass@host",
  )
}

///|
test "redact_url_keeps_authority_less_uri_query_unchanged" {
  assert_eq(
    @async_http_client.redact_url("https:?next=http://user:pass@host"),
    "https:?next=http://user:pass@host",
  )
}

///|
test "redact_url_keeps_authority_less_uri_fragment_unchanged" {
  assert_eq(
    @async_http_client.redact_url("http:#frag://user:pass@host"),
    "http:#frag://user:pass@host",
  )
}
