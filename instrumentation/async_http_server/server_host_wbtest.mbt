// White-box tests for the IPv6 bracket stripping used by `server.address`.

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
test "host_header_authority_strips_userinfo_and_rejects_a_trailing_at" {
  assert_eq(
    host_header_authority(
      ows_header_map([("Host", "user:secret@example.com:9090")]),
    ),
    Some("example.com:9090"),
  )
  assert_eq(host_header_authority(ows_header_map([("Host", "user@")])), None)
  assert_eq(host_header_authority(ows_header_map([])), None)
}

///|
test "strip_ipv6_brackets_removes_uri_delimiters" {
  assert_eq(strip_ipv6_brackets("[::1]"), "::1")
  assert_eq(strip_ipv6_brackets("[2001:db8::1]"), "2001:db8::1")
  assert_eq(strip_ipv6_brackets("[fe80::1%25eth0]"), "fe80::1%25eth0")
  assert_eq(strip_ipv6_brackets("::1"), "::1")
  assert_eq(strip_ipv6_brackets("example.com"), "example.com")
  assert_eq(strip_ipv6_brackets("127.0.0.1"), "127.0.0.1")
  assert_eq(strip_ipv6_brackets("["), "[")
  assert_eq(strip_ipv6_brackets("]"), "]")
}

///|
test "split_host_authority parses valid hosts" {
  assert_eq(split_host_authority("[::1]", 80), Some(("::1", 80)))
  assert_eq(split_host_authority("[::1]:8080", 80), Some(("::1", 8080)))
  assert_eq(split_host_authority("[::1]:", 443), Some(("::1", 443)))
  assert_eq(
    split_host_authority("[2001:db8::1]:4318", 80),
    Some(("2001:db8::1", 4318)),
  )
  assert_eq(
    split_host_authority("[::ffff:192.168.0.1]", 80),
    Some(("::ffff:192.168.0.1", 80)),
  )
  assert_eq(
    split_host_authority("[fe80::1%25eth0]", 80),
    Some(("fe80::1%25eth0", 80)),
  )
  assert_eq(split_host_authority("[v1.fe80]", 80), Some(("v1.fe80", 80)))
  assert_eq(split_host_authority("example.com", 80), Some(("example.com", 80)))
  assert_eq(
    split_host_authority("example.com:", 443),
    Some(("example.com", 443)),
  )
  assert_eq(
    split_host_authority("example.com:8080", 80),
    Some(("example.com", 8080)),
  )
  assert_eq(
    split_host_authority("example.com:not-a-port", 80),
    Some(("example.com", -1)),
  )
  assert_eq(split_host_authority("[::1]:not-a-port", 80), Some(("::1", -1)))
}

///|
test "split_host_authority validates reg-name percent encoding" {
  assert_eq(
    split_host_authority("exa%41mple.com", 80),
    Some(("exa%41mple.com", 80)),
  )
  assert_eq(
    split_host_authority("exa%2fmple.com", 80),
    Some(("exa%2fmple.com", 80)),
  )
  assert_eq(
    split_host_authority("exa%c3%a9mple.com", 80),
    Some(("exa%c3%a9mple.com", 80)),
  )
  assert_eq(split_host_authority("exa%zzmple.com", 80), None)
  assert_eq(split_host_authority("exa%2mple.com", 80), None)
  assert_eq(split_host_authority("exa%2Gmple.com", 80), None)
  assert_eq(split_host_authority("exa%", 80), None)
  assert_eq(split_host_authority("exa%2", 80), None)
  assert_eq(
    split_host_authority("exa%41mple.com:80%zz", 80),
    Some(("exa%41mple.com", -1)),
  )
}

///|
test "is_ipvfuture_literal requires a leading v" {
  assert_true(is_ipvfuture_literal("v1.a"[:]))
  assert_true(is_ipvfuture_literal("V1.a"[:]))
  assert_false(is_ipvfuture_literal("x1.a"[:]))
  assert_false(is_ipvfuture_literal("11.a"[:]))
}

///|
test "is_ipvfuture_literal rejects malformed versions and suffixes" {
  assert_false(is_ipvfuture_literal("v1ab"[:]))
  assert_false(is_ipvfuture_literal("vG.a"[:]))
  assert_false(is_ipvfuture_literal("v1.a@"[:]))
  assert_false(is_ipvfuture_literal("v1.a b"[:]))
}

///|
test "split_host_authority rejects malformed ipv6 literals" {
  assert_eq(split_host_authority("[::1", 80), None)
  assert_eq(split_host_authority("[::1]junk", 80), None)
  assert_eq(split_host_authority("[::1]junk:8080", 80), None)
  assert_eq(split_host_authority("[[::1]]", 80), None)
  assert_eq(split_host_authority("::1", 80), None)
  assert_eq(split_host_authority("2001:db8::1", 80), None)
  assert_eq(split_host_authority("example.com:8080:90", 80), None)
  assert_eq(split_host_authority("[::1]:80:90", 80), None)
  assert_eq(split_host_authority("[::1]:80]", 80), None)
  assert_eq(split_host_authority("[::1]:[80]", 80), None)
  assert_eq(split_host_authority("foo]", 80), None)
  assert_eq(split_host_authority("[hello]", 80), None)
  assert_eq(split_host_authority("[::1::2]", 80), None)
  assert_eq(split_host_authority("[1:2:3:4:5:6:7]", 80), None)
  assert_eq(split_host_authority("[1:2:3:4:5:6:7:8:9]", 80), None)
  assert_eq(split_host_authority("[1:2:3:4:5:6:7:8::]", 80), None)
  assert_eq(split_host_authority("[::ffff:999.1.1.1]", 80), None)
  assert_eq(split_host_authority("[::ffff:1.2.3]", 80), None)
  assert_eq(split_host_authority("[::ffff:192.168.000.1]", 80), None)
  assert_eq(split_host_authority("[::ffff:192.168.00.1]", 80), None)
  assert_eq(split_host_authority("[::ffff:192.168.0.01]", 80), None)
  assert_eq(split_host_authority("[fe80::1%]", 80), None)
  assert_eq(split_host_authority("[fe80::1%%]", 80), None)
  assert_eq(split_host_authority("[fe80::1%eth0%0]", 80), None)
  assert_eq(split_host_authority("[fe80::1%eth0%2]", 80), None)
  assert_eq(split_host_authority("[fe80::1%eth0:80]", 80), None)
  assert_eq(split_host_authority("[fe80::1%eth0/80]", 80), None)
  assert_eq(split_host_authority("[v.fe80]", 80), None)
  assert_eq(split_host_authority("[v1.]", 80), None)
}

///|
test "split_host_authority rejects whitespace and control characters" {
  for
    authority in [
      "exa mple.com", "exa\tmple.com", "exa\nmple.com", "exa\rmple.com", "example.com :8080",
      "[::1] ", "[:: 1]", "example.com:\u{0001}", "\u{007f}example.com",
    ] {
    assert_eq(split_host_authority(authority, 80), None)
  }
}

///|
test "split_host_authority rejects raw non-ascii reg-names" {
  for
    authority in [
      "héllo.example", "例え.example", "example.测试", "exa\u{0080}mple.com",
      "exa\u{00ff}mple.com:8080",
    ] {
    assert_eq(split_host_authority(authority, 80), None)
  }
}

///|
test "split_host_authority rejects forbidden URI authority characters" {
  for
    authority in [
      "exa\"mple.com", "exa<mple.com", "exa>mple.com", "exa@mple.com", "exa\\mple.com",
      "exa^mple.com", "exa`mple.com", "exa{mple.com", "exa|mple.com", "exa}mple.com",
      "example.com\\path", "example.com:80\"x\"", "user@example.com", "example.com:80@evil",
    ] {
    assert_eq(split_host_authority(authority, 80), None)
  }
}

///|
test "split_host_authority rejects URI delimiters" {
  assert_eq(split_host_authority("example.com/path", 80), None)
  assert_eq(split_host_authority("example.com?q=1", 80), None)
  assert_eq(split_host_authority("example.com#frag", 80), None)
  assert_eq(split_host_authority("/path", 80), None)
  assert_eq(split_host_authority("example.com:8080/path", 80), None)
}

///|
test "record_host_attributes ignores malformed host authorities" {
  for
    host in [
      "[::1", "[::1]junk", "[::1]junk:8080", "[[::1]]", "::1", "2001:db8::1", "example.com:8080:90",
      "[::1]:80:90", "[::1]:80]", "[::1]:[80]", "foo]", "example.com/path", "example.com?q=1",
      "example.com#frag", "exa\"mple.com", "exa<mple.com", "exa\\mple.com", "exa|mple.com",
      "exa%zzmple.com", "exa%2mple.com", "exa%2Gmple.com", "exa%", "exa%2", "héllo.example",
      "例え.example", "[hello]", "[::1::2]", "[1:2:3:4:5:6:7]", "[::ffff:999.1.1.1]",
    ] {
    let (span, exporter) = host_attribute_span()
    record_host_attributes(span, ows_header_map([("Host", host)]), "/")
    span.end()
    let data = exporter.exported_spans()[0]
    assert_eq(data.attributes.get(@sdk.SERVER_ADDRESS), None)
    assert_eq(data.attributes.get(@sdk.SERVER_PORT), None)
  }
}

///|
test "record_host_attributes ignores a malformed absolute authority" {
  let (span, exporter) = host_attribute_span()
  record_host_attributes(
    span,
    ows_header_map([("Host", "fallback.example.com")]),
    "http://[::1/path",
  )
  span.end()
  let data = exporter.exported_spans()[0]
  assert_eq(data.attributes.get(@sdk.SERVER_ADDRESS), None)
  assert_eq(data.attributes.get(@sdk.SERVER_PORT), None)
}

///|
test "record_host_attributes keeps a valid ipv6 host with an invalid port" {
  let (span, exporter) = host_attribute_span()
  record_host_attributes(
    span,
    ows_header_map([("Host", "[::1]:not-a-port")]),
    "/",
  )
  span.end()
  let data = exporter.exported_spans()[0]
  assert_eq(
    data.attributes.get(@sdk.SERVER_ADDRESS),
    Some(@sdk.StringValue("::1")),
  )
  assert_eq(data.attributes.get(@sdk.SERVER_PORT), None)
}

///|
test "record_host_attributes keeps an ipv4-tail ipv6 host" {
  let (span, exporter) = host_attribute_span()
  record_host_attributes(
    span,
    ows_header_map([("Host", "[::ffff:192.168.0.1]:8080")]),
    "/",
  )
  span.end()
  let data = exporter.exported_spans()[0]
  assert_eq(
    data.attributes.get(@sdk.SERVER_ADDRESS),
    Some(@sdk.StringValue("::ffff:192.168.0.1")),
  )
  assert_eq(data.attributes.get(@sdk.SERVER_PORT), Some(@sdk.IntValue(8080)))
}
