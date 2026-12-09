// OTLP Span.flags bits 8-9 describe whether the span's parent came from a
// remote peer. A known local parent (including a root span) sets the "known"
// bit, and a remote parent sets both the "known" and "is remote" bits.

///|
fn parent_remote_test_span(parent_is_remote : Bool?) -> @sdk.SpanData {
  { ..sample_span(), parent_is_remote, }
}

///|
fn parent_remote_root_span(parent_is_remote : Bool?) -> @sdk.SpanData {
  { ..sample_span(), parent_span_id: [], parent_is_remote, }
}

///|
fn parent_remote_json_span(parent_is_remote : Bool?) -> Json {
  let root = encode_json([parent_remote_test_span(parent_is_remote)])
  json_span_of(json_array_value(json_member(root, "resourceSpans"))[0], 0)
}

///|
test "protobuf_flags_encode_parent_remote_state" {
  let remote = link_test_span_fields(parent_remote_test_span(Some(true)))
  assert_eq(fixed32_value(first_of(remote, 16).unwrap()), 0x301)
  let local_parent = link_test_span_fields(parent_remote_test_span(Some(false)))
  assert_eq(fixed32_value(first_of(local_parent, 16).unwrap()), 0x101)
  let unknown = link_test_span_fields(parent_remote_test_span(None))
  assert_eq(fixed32_value(first_of(unknown, 16).unwrap()), 0x1)
}

///|
test "protobuf_flags_mark_root_parent_state_known" {
  let root = link_test_span_fields(parent_remote_root_span(Some(false)))
  assert_eq(fixed32_value(first_of(root, 16).unwrap()), 0x101)
}

///|
test "json_flags_mark_root_parent_state_known" {
  let root = encode_json([parent_remote_root_span(Some(false))])
  let span = json_span_of(
    json_array_value(json_member(root, "resourceSpans"))[0],
    0,
  )
  assert_eq(json_number_value(json_member(span, "flags")), 257.0)
}

///|
test "json_flags_encode_parent_remote_state" {
  assert_eq(
    json_number_value(json_member(parent_remote_json_span(Some(true)), "flags")),
    769.0,
  )
  assert_eq(
    json_number_value(
      json_member(parent_remote_json_span(Some(false)), "flags"),
    ),
    257.0,
  )
  assert_eq(
    json_number_value(json_member(parent_remote_json_span(None), "flags")),
    1.0,
  )
}

///|
fn parent_remote_flags_of_span(span : @sdk.SpanData) -> Int32 {
  fixed32_value(first_of(link_test_span_fields(span), 16).unwrap())
}

///|
fn parent_remote_json_flags_of_span(span : @sdk.SpanData) -> Double {
  let root = encode_json([span])
  let json_span = json_span_of(
    json_array_value(json_member(root, "resourceSpans"))[0],
    0,
  )
  json_number_value(json_member(json_span, "flags"))
}

///|
test "tracer_encodes_parent_state_and_random_trace_flag" {
  let exporter = @sdk.InMemorySpanExporter::new()
  let provider = @sdk.TracerProviderSdk::new(service_name="flags")
    .with_id_generator(@sdk.IdGenerator::random())
    .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
    .with_sampler(@sdk.Sampler::always_on())
  let tracer = provider.get_tracer("flags")
  let root = tracer.start_root_span("root")
  let local_child = tracer.start_span("local", parent=root.context())
  let remote_parent = @api.span_context(
    Array::make(16, 0x7),
    Array::make(8, 0x8),
    @api.TRACE_FLAGS_SAMPLED | @api.TRACE_FLAGS_RANDOM,
    is_remote=true,
  )
  let remote = tracer.start_span("remote", parent=remote_parent)
  remote.end()
  local_child.end()
  root.end()
  let spans = exporter.exported_spans()
  assert_eq(spans.length(), 3)
  assert_eq(parent_remote_flags_of_span(spans[0]), 0x303)
  assert_eq(parent_remote_json_flags_of_span(spans[0]), 771.0)
  assert_eq(parent_remote_flags_of_span(spans[1]), 0x103)
  assert_eq(parent_remote_json_flags_of_span(spans[1]), 259.0)
  assert_eq(parent_remote_flags_of_span(spans[2]), 0x103)
  assert_eq(parent_remote_json_flags_of_span(spans[2]), 259.0)
}
