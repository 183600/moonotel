// Blackbox tests for wrapping a SpanContext in a non-recording Span.

///|
#derive(@debug.Debug)
suberror WrapContextTestError {
  WrapContextTestError(String)
}

///|
fn wrap_context_fixture(seed : Int32) -> @api.SpanContext {
  @api.span_context(
    Array::make(16, seed),
    Array::make(8, seed + 1),
    @api.TRACE_FLAGS_SAMPLED,
    tracestate="vendor=value",
    is_remote=true,
  )
}

///|
test "wrap_context_preserves_the_supplied_span_context" {
  let context = wrap_context_fixture(7)
  let span = @sdk.SpanSdk::wrap_context(context)
  assert_false(span.is_recording())
  assert_false(span.is_ended())
  assert_true(span.context().is_valid())
  assert_true(span.context().is_remote())
  assert_true(span.context().is_sampled())
  assert_eq(span.context().trace_flags(), @api.TRACE_FLAGS_SAMPLED)
  assert_eq(span.context().tracestate(), "vendor=value")
  assert_eq(span.context().trace_id_hex(), context.trace_id_hex())
  assert_eq(span.context().span_id_hex(), context.span_id_hex())
  assert_eq(span.name(), "")
  assert_eq(span.kind(), @api.SpanKind::Internal)
  assert_eq(span.parent_span_id().length(), 0)
  assert_eq(span.parent_is_remote(), None)
  assert_eq(span.status(), @api.StatusCode::Unset)
  assert_eq(span.attributes().length(), 0)
  assert_eq(span.events().length(), 0)
  assert_eq(span.links().length(), 0)
  assert_eq(span.dropped_attributes_count(), 0)
  assert_eq(span.dropped_events_count(), 0)
  assert_eq(span.dropped_links_count(), 0)
}

///|
test "wrap_context_discards_mutations_and_never_exports" {
  let span = @sdk.SpanSdk::wrap_context(wrap_context_fixture(9))
  span.update_name("changed")
  span.set_attribute("key", @sdk.StringValue("value"))
  span.set_attributes(Map([("other", @sdk.StringValue("value"))]))
  span.set_string_attribute("string", "value")
  span.add_event("event")
  span.add_link(@sdk.SpanLink::new(wrap_context_fixture(10)))
  span.record_exception(WrapContextTestError("boom"))
  span.set_status(@api.StatusCode::Error, description="failed")
  assert_eq(span.name(), "")
  assert_eq(span.attributes().length(), 0)
  assert_eq(span.events().length(), 0)
  assert_eq(span.links().length(), 0)
  assert_eq(span.status(), @api.StatusCode::Unset)
  assert_eq(span.dropped_attributes_count(), 0)
  assert_eq(span.dropped_events_count(), 0)
  assert_eq(span.dropped_links_count(), 0)
  assert_false(span.is_recording())
  span.end(end_time_unix_nano=42L)
  assert_true(span.is_ended())
  assert_eq(span.end_time_unix_nano(), 42L)
  assert_false(span.is_recording())
  span.end(end_time_unix_nano=43L)
  assert_eq(span.end_time_unix_nano(), 42L)
}

///|
test "wrap_context_copies_the_supplied_context" {
  let context = wrap_context_fixture(11)
  let expected_trace_id = context.trace_id_hex()
  let expected_span_id = context.span_id_hex()
  let span = @sdk.SpanSdk::wrap_context(context)
  context.trace_id_view()[0] = 0
  context.trace_id_view()[1] = 0
  context.span_id_view()[0] = 0
  context.span_id_view()[1] = 0
  assert_eq(span.context().trace_id_hex(), expected_trace_id)
  assert_eq(span.context().span_id_hex(), expected_span_id)
  let exposed = span.context()
  exposed.trace_id_view()[2] = 0
  exposed.trace_id_view()[3] = 0
  assert_eq(span.context().trace_id_hex(), expected_trace_id)
}

///|
test "wrap_context_accepts_an_invalid_context" {
  let span = @sdk.SpanSdk::wrap_context(@api.invalid_span_context())
  assert_false(span.is_recording())
  assert_false(span.context().is_valid())
  assert_false(span.context().is_remote())
  assert_false(span.context().is_sampled())
  assert_eq(span.context().trace_flags(), 0)
  assert_eq(span.context().tracestate(), "")
  span.set_string_attribute("key", "value")
  span.add_event("event")
  span.set_status(@api.StatusCode::Error)
  span.end()
  assert_true(span.is_ended())
  assert_eq(span.attributes().length(), 0)
  assert_eq(span.events().length(), 0)
  assert_eq(span.status(), @api.StatusCode::Unset)
}

///|
test "wrap_context_replaces_an_invalid_context_with_an_empty_one" {
  let invalid = @api.span_context(
    Array::make(16, 0),
    Array::make(8, 0),
    @api.TRACE_FLAGS_SAMPLED,
    tracestate="vendor=value",
    is_remote=true,
  )
  assert_false(invalid.is_valid())
  let span = @sdk.SpanSdk::wrap_context(invalid)
  assert_false(span.is_recording())
  assert_false(span.context().is_valid())
  assert_false(span.context().is_remote())
  assert_false(span.context().is_sampled())
  assert_eq(span.context().trace_flags(), 0)
  assert_eq(span.context().tracestate(), "")
  assert_eq(span.context().trace_id_hex(), "00000000000000000000000000000000")
  assert_eq(span.context().span_id_hex(), "0000000000000000")
}

///|
test "wrap_context_replaces_a_zeroed_live_context_with_an_empty_one" {
  let context = wrap_context_fixture(13)
  let trace_id = context.trace_id_view()
  for i in 0..<16 {
    trace_id[i] = 0
  }
  let span_id = context.span_id_view()
  for i in 0..<8 {
    span_id[i] = 0
  }
  assert_true(context.is_valid())
  let span = @sdk.SpanSdk::wrap_context(context)
  assert_false(span.is_recording())
  assert_false(span.context().is_valid())
  assert_false(span.context().is_remote())
  assert_false(span.context().is_sampled())
  assert_eq(span.context().trace_flags(), 0)
  assert_eq(span.context().tracestate(), "")
  assert_eq(span.context().trace_id_hex(), "00000000000000000000000000000000")
  assert_eq(span.context().span_id_hex(), "0000000000000000")
}
