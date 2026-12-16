// Oversized raw `tracestate` values are normalized on every injection but are
// not retained as cache keys, so caller-supplied data cannot grow the global
// injection cache without bound.

///|
fn cache_wbtest_context(state : String) -> @api.SpanContext {
  let trace_id = @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap()
  let span_id = @api.bytes_from_hex("00f067aa0ba902b7").unwrap()
  @api.span_context(trace_id, span_id, 1).with_tracestate(state)
}

///|
fn cache_wbtest_repeated(c : Char, count : Int32) -> String {
  let sb = StringBuilder(capacity=count * 2)
  for i = 0; i < count; i = i + 1 {
    sb.write_char(c)
  }
  sb.to_string()
}

///|
test "oversized_invalid_tracestate_is_not_cached" {
  let state = "bad key=" + cache_wbtest_repeated('v', 600)
  let carrier = TextMapCarrier::new()
  inject(cache_wbtest_context(state), carrier)
  assert_eq(carrier.get(tracestate_header_name()), None)
  assert_eq(tracestate_inject_cache.get(state), None)
}

///|
test "oversized_valid_tracestate_is_normalized_without_being_cached" {
  let entry_text = "k=" + cache_wbtest_repeated('v', 100)
  let sb = StringBuilder()
  for i = 0; i < 6; i = i + 1 {
    if i > 0 {
      sb.write_char(',')
    }
    sb.write_char((48 + i).unsafe_to_char())
    sb.write_string(entry_text)
  }
  let state = sb.to_string()
  assert_true(state.length() > TRACESTATE_MAX_LENGTH)
  let carrier = TextMapCarrier::new()
  inject(cache_wbtest_context(state), carrier)
  let propagated = carrier.get(tracestate_header_name()).unwrap()
  assert_eq(Some(propagated), parse_tracestate(state))
  assert_true(propagated.length() <= TRACESTATE_MAX_LENGTH)
  assert_eq(tracestate_inject_cache.get(state), None)
}
