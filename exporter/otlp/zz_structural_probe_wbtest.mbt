///|
fn zz_hex(bytes : Bytes) -> String {
  @api.bytes_to_hex(bytes.to_array().map(fn(b) { b.to_int() }))
}

///|
fn zz_probe_span() -> @sdk.SpanData {
  let attributes : Map[String, @sdk.AttributeValue] = Map([
    ("http.request.method", @sdk.StringValue("GET")),
    ("http.response.status_code", @sdk.IntValue(200L)),
    ("empty", @sdk.StringValue("")),
    ("quote\"key", @sdk.StringValue("quote\"value\nline\t\u{1F600}")),
    ("negzero", @sdk.DoubleValue(-0.0)),
    ("ratio", @sdk.DoubleValue(1.5)),
    ("ok", @sdk.BoolValue(true)),
    ("tags", @sdk.StringArrayValue(["a", "", "with:colon"])),
    ("codes", @sdk.IntArrayValue([-9223372036854775808L, 7L])),
    ("weights", @sdk.DoubleArrayValue([0.5, -0.0])),
    ("flags", @sdk.BoolArrayValue([true, false])),
    ("empty_array", @sdk.StringArrayValue([])),
  ])
  let event_attributes : Map[String, @sdk.AttributeValue] = Map([
    ("exception.type", @sdk.StringValue("Boom")),
    ("exception.message", @sdk.StringValue("bad\nthing")),
  ])
  let link_attributes : Map[String, @sdk.AttributeValue] = Map([
    ("link.reason", @sdk.StringValue("retry")),
  ])
  let resource = @sdk.ResourceAttributes::new(
    Map([
      (@sdk.SERVICE_NAME, @sdk.StringValue("svc-\u{4E16}\u{754C}")),
      ("host.name", @sdk.StringValue("host-a")),
    ]),
    schema_url="https://resource/a",
  )
  let link_context = @api.span_context(
    @api.bytes_from_hex("0af7651916cd43dd8448eb211c80319c").unwrap(),
    @api.bytes_from_hex("b7ad6b7169203331").unwrap(),
    @api.TRACE_FLAGS_SAMPLED,
    tracestate="vendor=1",
    is_remote=true,
  )
  let invalid_link_context = @api.span_context(
    [],
    [],
    @api.TRACE_FLAGS_SAMPLED,
    tracestate="orphan=1",
    is_remote=true,
  )
  {
    name: "GET /v1/traces \"quoted\"\n\u{1F600}",
    span_context: @api.span_context(
      @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap(),
      @api.bytes_from_hex("00f067aa0ba902b7").unwrap(),
      @api.TRACE_FLAGS_SAMPLED | @api.TRACE_FLAGS_RANDOM,
      tracestate="vendor=1",
    ),
    parent_span_id: @api.bytes_from_hex("1122334455667788").unwrap(),
    parent_is_remote: Some(true),
    kind: @api.SpanKind::Client,
    start_time_unix_nano: -1L,
    end_time_unix_nano: 0x7FFFFFFFFFFFFFFFL,
    attributes,
    events: [
      {
        name: "exception",
        time_unix_nano: -3L,
        attributes: event_attributes,
        dropped_attributes_count: 4,
      },
      {
        name: "empty-event",
        time_unix_nano: 0L,
        attributes: Map([], capacity=1),
        dropped_attributes_count: 0,
      },
    ],
    links: [
      @sdk.SpanLink::{
        span_context: link_context,
        attributes: link_attributes,
        dropped_attributes_count: 2,
      },
      @sdk.SpanLink::{
        span_context: invalid_link_context,
        attributes: Map([], capacity=1),
        dropped_attributes_count: 0,
      },
    ],
    dropped_attributes_count: 5,
    dropped_events_count: 6,
    dropped_links_count: 7,
    status: @api.StatusCode::Error,
    status_description: "boom\n\"quoted\" \u{1F600}",
    resource,
    scope_name: "scope-a",
    scope_version: "1.2.3",
    scope_schema_url: "https://scope/a",
    scope_attributes: Map([
      ("scope.attr", @sdk.StringValue("value")),
      ("scope.num", @sdk.IntValue(9L)),
    ]),
  }
}

///|
fn zz_probe_batch() -> Array[@sdk.SpanData] {
  let base = zz_probe_span()
  let scope_b = { ..base, name: "scope-b op", scope_name: "scope-b", scope_version: "" }
  let schema_b = { ..base, name: "schema-b op", resource: @sdk.ResourceAttributes::new(base.resource.as_map(), schema_url="https://resource/b") }
  let scope_attrs_b = {
    ..base,
    name: "scope-attrs-b op",
    scope_attributes: Map([("scope.attr", @sdk.StringValue("other"))]),
  }
  let other_resource = {
    ..base,
    name: "other-resource op",
    resource: @sdk.ResourceAttributes::new(
      Map([(@sdk.SERVICE_NAME, @sdk.StringValue("other"))]),
    ),
  }
  let ok_status = { ..base, name: "ok op", status: @api.StatusCode::Ok, status_description: "ignored" }
  let unset_status = { ..base, name: "unset op", status: @api.StatusCode::Unset, status_description: "ignored too" }
  let local_parent = { ..base, name: "local-parent op", parent_is_remote: Some(false) }
  let no_parent = { ..base, name: "no-parent op", parent_span_id: [], parent_is_remote: None }
  [base, scope_b, schema_b, scope_attrs_b, other_resource, ok_status, unset_status, local_parent, no_parent]
}

///|
test "zz_structural_probe" {
  let spans = zz_probe_batch()
  println("ZZ_JSON=" + zz_hex(encode_trace_request_json(spans)))
  println("ZZ_PROTO=" + zz_hex(encode_trace_request(spans)))
}
