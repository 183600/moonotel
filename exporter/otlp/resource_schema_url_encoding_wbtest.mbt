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

///|
fn resource_schema_json_string(value : Json) -> String {
  match value {
    String(text) => text
    _ => abort("expected a JSON string")
  }
}

///|
fn resource_schema_json_member(value : Json, key : String) -> Json {
  match value {
    Object(object) =>
      match object.get(key) {
        Some(entry) => entry
        None => abort("missing JSON member: " + key)
      }
    _ => abort("expected a JSON object")
  }
}

///|
fn resource_schema_json_array(value : Json, key : String) -> Array[Json] {
  match resource_schema_json_member(value, key) {
    Array(items) => items
    _ => abort("expected a JSON array member: " + key)
  }
}

///|
fn resource_schema_json_has(value : Json, key : String) -> Bool {
  match value {
    Object(object) => object.get(key) is Some(_)
    _ => false
  }
}

///|
test "json with resource and scope schema urls is well formed" {
  let spans = [
    resource_schema_url_span(
      "op", "https://example.com/resource-schema", "https://example.com/scope-schema",
    ),
  ]
  let text = @utf8.decode_lossy(encode_trace_request_json(spans))
  let root = @json.parse(text) catch {
    err => abort("encoder produced invalid JSON: " + err.to_string())
  }
  let groups = resource_schema_json_array(root, "resourceSpans")
  assert_eq(groups.length(), 1)
  assert_eq(
    resource_schema_json_string(
      resource_schema_json_member(groups[0], "schemaUrl"),
    ),
    "https://example.com/resource-schema",
  )
  let scopes = resource_schema_json_array(groups[0], "scopeSpans")
  assert_eq(scopes.length(), 1)
  assert_eq(
    resource_schema_json_string(
      resource_schema_json_member(scopes[0], "schemaUrl"),
    ),
    "https://example.com/scope-schema",
  )
}

///|
test "json with only a resource schema url is well formed" {
  let spans = [
    resource_schema_url_span("one", "https://example.com/resource-schema", ""),
    resource_schema_url_span("two", "https://example.com/resource-schema", ""),
  ]
  let text = @utf8.decode_lossy(encode_trace_request_json(spans))
  let root = @json.parse(text) catch {
    err => abort("encoder produced invalid JSON: " + err.to_string())
  }
  let groups = resource_schema_json_array(root, "resourceSpans")
  assert_eq(groups.length(), 1)
  assert_eq(
    resource_schema_json_string(
      resource_schema_json_member(groups[0], "schemaUrl"),
    ),
    "https://example.com/resource-schema",
  )
  let scopes = resource_schema_json_array(groups[0], "scopeSpans")
  assert_eq(scopes.length(), 1)
  assert_false(resource_schema_json_has(scopes[0], "schemaUrl"))
}

///|
test "json with grouped resource and scope schema urls is well formed" {
  let spans = [
    resource_schema_url_span(
      "a", "https://example.com/resource-a", "https://example.com/scope-a",
    ),
    resource_schema_url_span(
      "b", "https://example.com/resource-b", "https://example.com/scope-b",
    ),
  ]
  let text = @utf8.decode_lossy(encode_trace_request_json(spans))
  let root = @json.parse(text) catch {
    err => abort("encoder produced invalid JSON: " + err.to_string())
  }
  let groups = resource_schema_json_array(root, "resourceSpans")
  assert_eq(groups.length(), 2)
  assert_eq(
    resource_schema_json_string(
      resource_schema_json_member(groups[0], "schemaUrl"),
    ),
    "https://example.com/resource-a",
  )
  assert_eq(
    resource_schema_json_string(
      resource_schema_json_member(groups[1], "schemaUrl"),
    ),
    "https://example.com/resource-b",
  )
  let scopes_a = resource_schema_json_array(groups[0], "scopeSpans")
  let scopes_b = resource_schema_json_array(groups[1], "scopeSpans")
  assert_eq(scopes_a.length(), 1)
  assert_eq(scopes_b.length(), 1)
  assert_eq(
    resource_schema_json_string(
      resource_schema_json_member(scopes_a[0], "schemaUrl"),
    ),
    "https://example.com/scope-a",
  )
  assert_eq(
    resource_schema_json_string(
      resource_schema_json_member(scopes_b[0], "schemaUrl"),
    ),
    "https://example.com/scope-b",
  )
}
