// The OTLP `ResourceSpans.schema_url` field carries the resource's schema URL.
// It is independent of `ScopeSpans.schema_url`, so both must survive encoding
// even when they differ.

///|
fn resource_schema_url_span(
  name : String,
  resource_schema_url : String,
  scope_schema_url : String,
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
    resource: @sdk.ResourceAttributes::new(
      Map([("service.name", @sdk.StringValue("checkout"))]),
      schema_url=resource_schema_url,
    ),
    scope_name: "scope",
    scope_version: "1.0",
    scope_schema_url,
    scope_attributes: Map([], capacity=1),
  }
}

///|
test "json_encodes_resource_and_scope_schema_urls_independently" {
  let spans = [
    resource_schema_url_span(
      "op", "https://example.com/resource-schema", "https://example.com/scope-schema",
    ),
  ]
  assert_true(spans_share_one_group(spans, spans[0]))
  let json = @utf8.decode_lossy(encode_trace_request_json(spans))
  assert_true(
    json.contains("\"schemaUrl\":\"https://example.com/resource-schema\""),
  )
  assert_true(
    json.contains("\"schemaUrl\":\"https://example.com/scope-schema\""),
  )
}

///|
test "protobuf_encodes_resource_and_scope_schema_urls_independently" {
  let spans = [
    resource_schema_url_span(
      "op", "https://example.com/resource-schema", "https://example.com/scope-schema",
    ),
  ]
  let protobuf = @utf8.decode_lossy(encode_trace_request(spans))
  assert_true(protobuf.contains("https://example.com/resource-schema"))
  assert_true(protobuf.contains("https://example.com/scope-schema"))
}

///|
test "json_encodes_resource_schema_url_for_each_grouped_resource" {
  let spans = [
    resource_schema_url_span(
      "a", "https://example.com/resource-a", "https://example.com/scope",
    ),
    resource_schema_url_span(
      "b", "https://example.com/resource-b", "https://example.com/scope",
    ),
  ]
  assert_false(spans_share_one_group(spans, spans[0]))
  let json = @utf8.decode_lossy(encode_trace_request_json(spans))
  assert_true(json.contains("\"schemaUrl\":\"https://example.com/resource-a\""))
  assert_true(json.contains("\"schemaUrl\":\"https://example.com/resource-b\""))
}

///|
test "protobuf_encodes_resource_schema_url_for_each_grouped_resource" {
  let spans = [
    resource_schema_url_span(
      "a", "https://example.com/resource-a", "https://example.com/scope",
    ),
    resource_schema_url_span(
      "b", "https://example.com/resource-b", "https://example.com/scope",
    ),
  ]
  let protobuf = @utf8.decode_lossy(encode_trace_request(spans))
  assert_true(protobuf.contains("https://example.com/resource-a"))
  assert_true(protobuf.contains("https://example.com/resource-b"))
}

///|
test "encoders_omit_an_empty_resource_schema_url" {
  let spans = [
    resource_schema_url_span("op", "", "https://example.com/scope-schema"),
  ]
  let json = @utf8.decode_lossy(encode_trace_request_json(spans))
  assert_false(json.contains("\"schemaUrl\":\"\""))
  let protobuf = encode_trace_request(spans)
  assert_true(protobuf.length() > 0)
}
