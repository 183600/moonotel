// Boundary behavior of the W3C tracestate 512-character recommendation:
// whole entries are dropped (entries longer than 128 characters first, then
// entries from the end), never split.

///|
fn length_limit_repeated(c : Char, count : Int32) -> String {
  let sb = StringBuilder(capacity=count * 2)
  for i = 0; i < count; i = i + 1 {
    sb.write_char(c)
  }
  sb.to_string()
}

///|
fn length_limit_entry(key : String, value_length : Int32) -> String {
  key + "=" + length_limit_repeated('v', value_length)
}

///|
fn length_limit_join(entries : Array[String]) -> String {
  let sb = StringBuilder()
  for i, entry in entries {
    if i > 0 {
      sb.write_char(',')
    }
    sb.write_string(entry)
  }
  sb.to_string()
}

///|
test "tracestate_exactly_512_characters_is_preserved" {
  let header = length_limit_join([
    length_limit_entry("k0", 97),
    length_limit_entry("k1", 97),
    length_limit_entry("k2", 97),
    length_limit_entry("k3", 97),
    length_limit_entry("k4", 105),
  ])
  assert_eq(header.length(), 512)
  let state = @propagation.Tracestate::parse(header).unwrap()
  assert_eq(state.length(), 5)
  assert_eq(state.to_header(), header)
  assert_eq(@propagation.parse_tracestate(header), Some(header))
}

///|
test "tracestate_truncation_drops_every_entry_longer_than_128" {
  let header = length_limit_join([
    length_limit_entry("k0", 126),
    length_limit_entry("s", 1),
    length_limit_entry("k1", 126),
    length_limit_entry("k2", 126),
    length_limit_entry("k3", 126),
  ])
  assert_eq(header.length(), 523)
  let state = @propagation.Tracestate::parse(header).unwrap()
  assert_eq(state.length(), 1)
  assert_eq(state.get("s"), Some("v"))
  assert_eq(state.get("k0"), None)
  assert_eq(state.get("k1"), None)
  assert_eq(state.get("k2"), None)
  assert_eq(state.get("k3"), None)
  assert_eq(state.to_header(), "s=v")
  assert_eq(@propagation.parse_tracestate(header), Some("s=v"))
}

///|
test "tracestate_parse_drops_a_trailing_entry_when_over_512" {
  let header = length_limit_join([
    length_limit_entry("k0", 97),
    length_limit_entry("k1", 97),
    length_limit_entry("k2", 97),
    length_limit_entry("k3", 97),
    length_limit_entry("k4", 106),
  ])
  assert_eq(header.length(), 513)
  let state = @propagation.Tracestate::parse(header).unwrap()
  assert_eq(state.length(), 4)
  assert_eq(state.get("k4"), None)
  let truncated = state.to_header()
  assert_eq(truncated.length(), 403)
  assert_eq(@propagation.parse_tracestate(header), Some(truncated))
}

///|
test "tracestate_truncation_removes_a_large_entry_before_short_tails" {
  let header = length_limit_join([
    length_limit_entry("s1", 117),
    length_limit_entry("big", 125),
    length_limit_entry("s2", 117),
    length_limit_entry("s3", 117),
  ])
  assert_eq(header.length(), 492)
  let state = @propagation.Tracestate::parse(header).unwrap()
  assert_eq(state.length(), 4)
  let state = state.add("new", length_limit_repeated('w', 50))
  // The 129-character `big` entry is removed first; the short `s3` tail
  // survives even though dropping it alone would also fit under 512.
  assert_eq(state.get("big"), None)
  assert_eq(state.get("new"), Some(length_limit_repeated('w', 50)))
  assert_eq(state.get("s3"), Some(length_limit_repeated('v', 117)))
  assert_eq(state.length(), 4)
  assert_eq(state.to_header().length(), 417)
}

///|
test "inject_truncates_a_long_context_tracestate" {
  let header = length_limit_join([
    length_limit_entry("k0", 97),
    length_limit_entry("k1", 97),
    length_limit_entry("k2", 97),
    length_limit_entry("k3", 97),
    length_limit_entry("k4", 97),
    length_limit_entry("k5", 97),
  ])
  assert_eq(header.length(), 605)
  let sc = @api.span_context(
    @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap(),
    @api.bytes_from_hex("00f067aa0ba902b7").unwrap(),
    1,
    tracestate=header,
  )
  let carrier = @propagation.TextMapCarrier::new()
  @propagation.inject(sc, carrier)
  let propagated = carrier.get("tracestate").unwrap()
  assert_eq(propagated.length(), 504)
  assert_eq(propagated, @propagation.parse_tracestate(header).unwrap())
  assert_eq(
    carrier.get("traceparent"),
    Some("00-4bf92f359d1e75b7618a2d1f3c4e5a6b-00f067aa0ba902b7-01"),
  )
}

///|
test "tracestate_add_drops_rightmost_entries_to_stay_within_512" {
  let header = length_limit_join([
    length_limit_entry("k0", 97),
    length_limit_entry("k1", 97),
    length_limit_entry("k2", 97),
    length_limit_entry("k3", 97),
    length_limit_entry("k4", 97),
  ])
  assert_eq(header.length(), 504)
  let state = @propagation.Tracestate::parse(header).unwrap()
  let value = length_limit_repeated('w', 50)
  let state = state.add("new", value)
  assert_eq(state.length(), 5)
  assert_eq(state.get("new"), Some(value))
  assert_eq(state.get("k4"), None)
  assert_eq(state.get("k0"), Some(length_limit_repeated('v', 97)))
  assert_eq(state.to_header().length(), 458)
}

///|
test "tracestate_update_drops_rightmost_entries_to_stay_within_512" {
  let header = length_limit_join([
    length_limit_entry("k0", 97),
    length_limit_entry("k1", 97),
    length_limit_entry("k2", 97),
    length_limit_entry("k3", 97),
    length_limit_entry("k4", 97),
  ])
  let state = @propagation.Tracestate::parse(header).unwrap()
  let value = length_limit_repeated('w', 124)
  let state = state.update("k0", value)
  assert_eq(state.length(), 4)
  assert_eq(state.get("k0"), Some(value))
  assert_eq(state.get("k4"), None)
  assert_eq(state.get("k1"), Some(length_limit_repeated('v', 97)))
  assert_eq(state.to_header().length(), 430)
}

///|
test "inject_drops_a_malformed_context_tracestate_over_512" {
  let header = length_limit_entry("bad key", 600)
  assert_true(header.length() > 512)
  let sc = @api.span_context(
    @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap(),
    @api.bytes_from_hex("00f067aa0ba902b7").unwrap(),
    1,
    tracestate=header,
  )
  let carrier = @propagation.TextMapCarrier::new()
  carrier.set("tracestate", "stale=1")
  @propagation.inject(sc, carrier)
  assert_eq(carrier.get("tracestate"), None)
  assert_eq(
    carrier.get("traceparent"),
    Some("00-4bf92f359d1e75b7618a2d1f3c4e5a6b-00f067aa0ba902b7-01"),
  )
}

///|
test "inject_drops_a_valid_tracestate_that_loses_every_member" {
  // One well-formed member over the 512-character limit: a 256-character key,
  // `=`, and a 256-character value. The member is also longer than 128
  // characters, so truncation drops it and leaves an empty (but valid)
  // tracestate. A stale header must not survive next to the new traceparent.
  let header = length_limit_entry(length_limit_repeated('a', 256), 256)
  assert_eq(header.length(), @propagation.TRACESTATE_MAX_LENGTH + 1)
  let state = @propagation.Tracestate::parse(header).unwrap()
  assert_eq(state.length(), 0)
  assert_eq(state.to_header(), "")
  assert_eq(@propagation.parse_tracestate(header), Some(""))
  let sc = @api.span_context(
    @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap(),
    @api.bytes_from_hex("00f067aa0ba902b7").unwrap(),
    1,
    tracestate=header,
  )
  let carrier = @propagation.TextMapCarrier::new()
  carrier.set("tracestate", "stale=1")
  @propagation.inject(sc, carrier)
  assert_eq(carrier.get("tracestate"), None)
  assert_eq(
    carrier.get("traceparent"),
    Some("00-4bf92f359d1e75b7618a2d1f3c4e5a6b-00f067aa0ba902b7-01"),
  )
}
