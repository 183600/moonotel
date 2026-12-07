// OTLP encoding of instrumentation scope attributes and schema URLs. Scope
// identity is the tuple (name, version, schema URL, attributes): spans that
// differ in any component must be exported in separate ScopeSpans groups.

///|
fn scope_metadata_span(
  name : String,
  scope : String,
  version : String,
  schema_url : String,
  attributes : Map[String, @sdk.AttributeValue],
) -> @sdk.SpanData {
  @sdk.SpanData::{
    name,
    span_context: @api.span_context(
      @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap(),
      @api.bytes_from_hex("00f067aa0ba902b7").unwrap(),
      @api.TRACE_FLAGS_SAMPLED,
    ),
    parent_span_id: [],
    parent_is_remote: None,
    kind: @api.SpanKind::Internal,
    start_time_unix_nano: 1L,
    end_time_unix_nano: 2L,
    attributes: Map([], capacity=1),
    events: [],
    links: [],
    dropped_attributes_count: 0,
    dropped_events_count: 0,
    dropped_links_count: 0,
    status: @api.StatusCode::Unset,
    status_description: "",
    resource: @sdk.ResourceAttributes::new(Map([], capacity=1)),
    scope_name: scope,
    scope_version: version,
    scope_schema_url: schema_url,
    scope_attributes: attributes,
  }
}

///|
test "otlp_json_encodes_scope_attributes_and_schema_url" {
  let attributes : Map[String, @sdk.AttributeValue] = Map([
    ("scope.attr", @sdk.StringValue("value")),
  ])
  let encoded = encode_trace_request_json([
    scope_metadata_span(
      "op", "scope-name", "1.2.3", "https://example.com/schema", attributes,
    ),
  ])
  let text = @utf8.decode_lossy(encoded)
  assert_true(text.contains("\"name\":\"scope-name\""))
  assert_true(text.contains("\"version\":\"1.2.3\""))
  assert_true(
    text.contains(
      "\"attributes\":[{\"key\":\"scope.attr\",\"value\":{\"stringValue\":\"value\"}}]",
    ),
  )
  assert_true(text.contains("\"schemaUrl\":\"https://example.com/schema\""))
}

///|
test "otlp_protobuf_encodes_scope_attributes_and_schema_url" {
  let attributes : Map[String, @sdk.AttributeValue] = Map([
    ("scope.attr", @sdk.StringValue("scope-value")),
  ])
  let encoded = encode_trace_request([
    scope_metadata_span(
      "op", "scope-name", "1.2.3", "https://example.com/schema", attributes,
    ),
  ])
  let text = @utf8.decode_lossy(encoded)
  assert_true(text.contains("scope-name"))
  assert_true(text.contains("1.2.3"))
  assert_true(text.contains("scope.attr"))
  assert_true(text.contains("scope-value"))
  assert_true(text.contains("https://example.com/schema"))
}

///|
test "scope_identity_groups_by_schema_url_and_attributes" {
  let empty : Map[String, @sdk.AttributeValue] = Map([], capacity=1)
  let attributes_a : Map[String, @sdk.AttributeValue] = Map([
    ("scope.attr", @sdk.StringValue("a")),
  ])
  let attributes_b : Map[String, @sdk.AttributeValue] = Map([
    ("scope.attr", @sdk.StringValue("b")),
  ])
  let spans = [
    scope_metadata_span("same-schema-1", "scope", "1.0", "https://a", empty),
    scope_metadata_span("other-schema", "scope", "1.0", "https://b", empty),
    scope_metadata_span("attrs-a", "scope", "1.0", "https://a", attributes_a),
    scope_metadata_span("attrs-b", "scope", "1.0", "https://a", attributes_b),
    scope_metadata_span("same-schema-2", "scope", "1.0", "https://a", empty),
  ]
  assert_false(spans_share_one_group(spans, spans[0]))
  let groups = group_spans(spans)
  assert_eq(groups.length(), 1)
  let scopes = groups[0].scopes
  assert_eq(scopes.length(), 4)
  assert_eq(scopes[0].scope_schema_url, "https://a")
  assert_eq(scopes[0].scope_attributes.length(), 0)
  assert_eq(scopes[0].spans.length(), 2)
  assert_eq(scopes[0].spans[0].name, "same-schema-1")
  assert_eq(scopes[0].spans[1].name, "same-schema-2")
  assert_eq(scopes[1].scope_schema_url, "https://b")
  assert_eq(scopes[1].spans.length(), 1)
  assert_eq(scopes[2].scope_attributes.length(), 1)
  assert_eq(scopes[2].spans[0].name, "attrs-a")
  assert_eq(scopes[3].scope_attributes.length(), 1)
  assert_eq(scopes[3].spans[0].name, "attrs-b")
}

///|
test "scope_metadata_multi_group_encode_preserves_each_schema_url" {
  let empty : Map[String, @sdk.AttributeValue] = Map([], capacity=1)
  let spans = [
    scope_metadata_span("span-a", "scope", "1.0", "https://schema/a", empty),
    scope_metadata_span("span-b", "scope", "1.0", "https://schema/b", empty),
    scope_metadata_span("span-c", "scope", "1.0", "https://schema/c", empty),
  ]
  assert_false(spans_share_one_group(spans, spans[0]))
  let json = @utf8.decode_lossy(encode_trace_request_json(spans))
  assert_true(json.contains("\"schemaUrl\":\"https://schema/a\""))
  assert_true(json.contains("\"schemaUrl\":\"https://schema/b\""))
  assert_true(json.contains("\"schemaUrl\":\"https://schema/c\""))
  assert_true(json.contains("\"name\":\"span-a\""))
  assert_true(json.contains("\"name\":\"span-b\""))
  assert_true(json.contains("\"name\":\"span-c\""))
  let protobuf = @utf8.decode_lossy(encode_trace_request(spans))
  assert_true(protobuf.contains("https://schema/a"))
  assert_true(protobuf.contains("https://schema/b"))
  assert_true(protobuf.contains("https://schema/c"))
  assert_true(protobuf.contains("span-a"))
  assert_true(protobuf.contains("span-b"))
  assert_true(protobuf.contains("span-c"))
}

///|
test "scope_metadata_only_batch_uses_single_group_fast_path" {
  let attributes : Map[String, @sdk.AttributeValue] = Map([
    ("scope.attr", @sdk.IntValue(7L)),
  ])
  let spans = [
    scope_metadata_span("a", "scope", "1.0", "https://a", attributes),
    scope_metadata_span("b", "scope", "1.0", "https://a", attributes),
  ]
  assert_true(spans_share_one_group(spans, spans[0]))
  let json = @utf8.decode_lossy(encode_trace_request_json(spans))
  assert_true(json.contains("\"schemaUrl\":\"https://a\""))
  assert_true(json.contains("\"intValue\":\"7\""))
  let protobuf = @utf8.decode_lossy(encode_trace_request(spans))
  assert_true(protobuf.contains("https://a"))
}
